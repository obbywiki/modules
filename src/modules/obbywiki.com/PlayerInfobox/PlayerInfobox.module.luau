-- inspired by scw

-- infobox should cover all use cases like developers, community, content creators, etc.

local PlayerInfobox = {}

local months_full = {'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'}

local function month_by_index(month)
	return months_full[month] or 'N/A'
end

local function get_comma_val(num)
	local formatted = num
	while true do  
		local k;

		formatted, k = string.gsub(formatted, "^(-?%d+)(%d%d%d)", '%1,%2')
		if (k==0) then
			break
		end
	end
	return formatted
end

local function page_exists(page_title)
    local title = mw.title.new(page_title)
    return title and title.exists
end

local apiunto = mw.ext.Apiunto

local function cargo_escape(str)
	return tostring(str):gsub("'", "''")
end

local function normalize_username(name)
	if type(name) ~= 'string' then return nil end

	local cleaned = mw.text.trim(name)
	cleaned = string.gsub(cleaned, '^[@~]+', '')
	cleaned = mw.text.trim(cleaned)

	if cleaned == '' then return nil end

	return cleaned
end

local function build_holds_clause(column, handles)
	local parts = {}

	for _, handle in ipairs(handles) do
		table.insert(parts, column .. " HOLDS '" .. cargo_escape(handle) .. "'")
	end

	if #parts == 1 then return parts[1] end

	return '(' .. table.concat(parts, ' OR ') .. ')'
end

local function build_eq_clause(column, handles)
	local parts = {}

	for _, handle in ipairs(handles) do
		table.insert(parts, column .. " = '" .. cargo_escape(handle) .. "'")
	end

	if #parts == 1 then
		return parts[1]
	end

	return '(' .. table.concat(parts, ' OR ') .. ')'
end

local function fetch_json(source, uri, args)
	local raw = apiunto.fetch(source, uri, args)
	if type(raw) ~= 'string' or raw == '' or raw == 'Could not retrieve API Data' then return nil, raw or 'no response' end

	local ok, decoded = pcall(mw.text.jsonDecode, raw)
	if not ok or type(decoded) ~= 'table' then return nil, 'invalid JSON' end

	return decoded
end



local smm = {
	twitter = {
		icon = 'External Twitter Coloured Small.webp',
		url = 'https://twitter.com/',
		display = 'Twitter',
	},
	bsky = {
		icon = 'External BlueSky White Small.png',
		url = 'https://bsky.app/profile/',
		display = 'BlueSky',
	},
	youtube = {
		icon = 'External YouTube White Small.png',
		url = 'https://youtube.com/@',
		display = 'YouTube',
	},
	discord = {
		icon = 'External Discord White Small.png',
		url = 'https://discord.com/invite/',
		display = 'Discord',
	},
	guilded = {
		icon = 'External Guilded White Small.png',
		url = 'https://guilded.gg/',
		display = 'Guilded',
	},
	roblox = {
		icon = 'External Roblox White Small.png',
		url = 'https://roblox.com/users/profile?username=',
		display = 'Roblox',
	},
	website = {
		icon = 'GoogleMaterialIcons-Globe.svg',
		url = 'https://',
		display = 'Website',
	},
	wiki = {
		icon = 'External MediaWiki White Small.png',
		url = 'https://',
		display = 'MediaWiki',
	},
}

local cargo = mw.ext.cargo

local player_schema = {
	["_table"] = "Players",

	display_name = "String",
	username = "String",
	past_usernames = "List (,) of String",
	is_verified = "Boolean",
	user_id = "String",

	total_obbies = "Integer",
	total_visits = "Float",

	most_popular_obby = "String",
	most_recent_obby = "String",

	image = "String",
	headshot = "String",

	activity = "String",

	year = "Integer",
	month = "Integer",
	day = "Integer",
}

function PlayerInfobox.declare(frame)
	return cargo.declare( player_schema )
end

function PlayerInfobox.store(frame, data)
	local store_args = { '_table=' .. player_schema._table }

	for k, v in pairs(data) do
        if v ~= nil and v ~= '' then
            table.insert(store_args, k .. '=' .. tostring(v))
        end
    end

	return frame:callParserFunction{ name = '#cargo_store', args = store_args }
end

function PlayerInfobox.main( frame )
    local InfoboxNeue = require( 'Module:InfoboxNeue' )

    local test = InfoboxNeue:new( {
		placeholderImage = 'Standard11placeholder.webp'
	} )

    local args = require( 'Module:Arguments' ).getArgs( frame )

    local player_user_name = mw.title.getCurrentTitle().text
	local player_display_name
    local player_user_id = args.user_id or args.id or 1

	local player_total_obbies = args.obbies or args.games or 0

	local player_user_name_unformatted = player_user_name

	player_user_name_unformatted = string.gsub(player_user_name_unformatted, '@', '')
	player_user_name_unformatted = string.gsub(player_user_name_unformatted, '~', '')

	local player_roles = args.roles or args.known_for or 'player'
	-- player,developer,content-creator

	player_roles = string.lower(player_roles)

	local roles = {}

	for _, v in pairs(string.split(player_roles, ',')) do
		if table.find({'player','developer','content-creator'}, v) then
			table.insert(roles, v)
		else
			if v == 'influencer' then
				table.insert(roles, 'content-creator')
			end
		end
	end
	
    local player_creation_year, player_creation_month, player_creation_day, player_creation_month_num
	local player_is_verified = false
	
	local player_current_ccu = 0 -- track users total ccu across all obbies on obby wiki TODO
	local player_total_visits = args.visits or args.total_visits or 0
	local player_total_likes = 0
	local player_total_dislikes = 0
	local player_total_favorites = 0
	
	local thumb = args.image or args.thumbnail or args.thumb

	local player_user_name_raw
	local player_display_name_raw
	local player_is_terminated = false
	local past_usernames = {}
	local past_usernames_seen = {}

	local function add_past_username(name, current_lower)
		local cleaned = normalize_username(name)

		if not cleaned then return end

		local lowered = string.lower(cleaned)

		if current_lower and lowered == current_lower then return end
		if past_usernames_seen[lowered] then return end

		past_usernames_seen[lowered] = true
		table.insert(past_usernames, cleaned)
	end

	if player_user_id then
		local s, row = pcall(fetch_json, 'RobloxUsers', 'v1/users/' .. tostring(player_user_id))
		if not s then
			row = nil
		end
		mw.log(row)

		if row and row.name then
			player_user_name_raw = '@' .. row.name
			player_display_name = row.displayName or row.name
			player_display_name_raw = row.displayName or row.name
			player_is_verified = row.hasVerifiedBadge or false

			player_user_name = string.format(
				'[https://www.roblox.com/users/%s/profile %s%s]',
				player_user_id,
				player_user_name_raw,
				(row.hasVerifiedBadge and '  [[File:Roblox_Verification_Badge.svg|12px|alt=Verified|link=]]') or ''
			)

			player_display_name = string.format(
				'[https://www.roblox.com/users/%s/profile %s%s]',
				player_user_id,
				player_display_name,
				(row.hasVerifiedBadge and '  [[File:Roblox_Verification_Badge.svg|12px|alt=Verified|link=]]') or ''
			)
		end

		if row and row.isBanned and row.isBanned == true then
			player_is_terminated = true
		end

		if row and row.created then
			-- e.g., 2018-06-25T07:34:11.183Z

			local year, month, day = row.created:match('^([%d]+)-([%d]+)-([%d]+)T')
			player_creation_year = year
			player_creation_month = month_by_index(tonumber(month))
			player_creation_month_num = tonumber(month)
			player_creation_day = day
		end

		local current_lower = string.lower((row and row.name) or player_user_name_unformatted)

		local hist_ok, hist_res = pcall(
			fetch_json,
			'RobloxUsers',
			'v1/users/' .. tostring(player_user_id) .. '/username-history',
			{ limit = 100, sortOrder = 'Desc' }
		)

		if hist_ok and hist_res and type(hist_res.data) == 'table' then
			for _, entry in ipairs(hist_res.data) do
				if type(entry) == 'table' and entry.name then
					add_past_username(entry.name, current_lower)
				end
			end
		elseif mw.ext.cargo and mw.ext.cargo.query then
			local cached_ok, cached_rows = pcall(mw.ext.cargo.query, 'Players', 'past_usernames', {
				where = "user_id = '" .. cargo_escape(tostring(player_user_id)) .. "'",
				limit = 1,
			})

			if cached_ok and cached_rows and cached_rows[1] and type(cached_rows[1].past_usernames) == 'string' and cached_rows[1].past_usernames ~= '' then
				for _, entry in ipairs(string.split(cached_rows[1].past_usernames, ',')) do
					add_past_username(entry, current_lower)
				end
			end
		end
	end

	local current_username_clean = (player_user_name_raw and string.sub(player_user_name_raw, 2)) or player_user_name_unformatted
	local current_username_lower = string.lower(current_username_clean)

	local manual_past = args.past_usernames or args.aliases
	if type(manual_past) == 'string' and manual_past ~= '' then
		for _, entry in ipairs(string.split(manual_past, ',')) do
			add_past_username(entry, current_username_lower)
		end
	end

	--

	local most_popular_obby = { name = ''; visits = 0; year = ''; month = ''; image = '' }
	local most_popular_obby_contributed = { name = ''; visits = 0; year = ''; month = ''; image = '' }
	local most_recent_obby = { name = ''; visits = 0; year = ''; month = ''; image = '' }
	local most_popular_group = { name = ''; creator = ''; members = 0; year = ''; month = ''; image = '' }

	local player_contributed_obbies = 0
	local player_contributed_visits = 0
	local player_contributed_likes = 0
	local player_contributed_dislikes = 0
	local player_contributed_favorites = 0

	local player_owned_obbies = 0
	local player_owned_visits = 0
	local player_owned_likes = 0
	local player_owned_dislikes = 0
	local player_owned_favorites = 0

	if mw.ext.cargo and mw.ext.cargo.query then
		local target_user = player_user_name_raw or ("@" .. player_user_name_unformatted)
		local query_handles = { target_user }
		local max_past_in_query = 25

		for idx, past_name in ipairs(past_usernames) do
			if idx > max_past_in_query then break end

			table.insert(query_handles, '@' .. past_name)
		end

		local developers_where = build_holds_clause('developers', query_handles)
		local creator_where = build_eq_clause('creator', query_handles) .. ' AND NOT ' .. developers_where
		local contributors_where = build_holds_clause('contributors', query_handles)

		local data = mw.ext.cargo.query('Obbies', 'COUNT(*)=count, SUM(visits)=total_visits, SUM(likes)=total_likes, SUM(dislikes)=total_dislikes, SUM(favorites)=total_favorites', {
			where = developers_where
		})

		if data and data[1] then
			player_total_obbies = tonumber(data[1].count) or 0
			player_total_visits = tonumber(data[1].total_visits) or 0
			player_total_likes = tonumber(data[1].total_likes) or 0
			player_total_dislikes = tonumber(data[1].total_dislikes) or 0
			player_total_favorites = tonumber(data[1].total_favorites) or 0
		end

		local owned_data = mw.ext.cargo.query('Obbies', 'COUNT(*)=count, SUM(visits)=total_visits, SUM(likes)=total_likes, SUM(dislikes)=total_dislikes, SUM(favorites)=total_favorites', {
			where = creator_where
		})

		if owned_data and owned_data[1] then
			player_owned_obbies = tonumber(owned_data[1].count) or 0
			player_owned_visits = tonumber(owned_data[1].total_visits) or 0
			player_owned_likes = tonumber(owned_data[1].total_likes) or 0
			player_owned_dislikes = tonumber(owned_data[1].total_dislikes) or 0
			player_owned_favorites = tonumber(owned_data[1].total_favorites) or 0
		end

		local contributors_data = mw.ext.cargo.query('Obbies', 'COUNT(*)=count, SUM(visits)=total_visits, SUM(likes)=total_likes, SUM(dislikes)=total_dislikes, SUM(favorites)=total_favorites', {
			where = contributors_where
		})

		if contributors_data and contributors_data[1] then
			player_contributed_obbies = tonumber(contributors_data[1].count) or 0
			player_contributed_visits = tonumber(contributors_data[1].total_visits) or 0
			player_contributed_likes = tonumber(contributors_data[1].total_likes) or 0
			player_contributed_dislikes = tonumber(contributors_data[1].total_dislikes) or 0
			player_contributed_favorites = tonumber(contributors_data[1].total_favorites) or 0
		end

		--

		local popular_data = mw.ext.cargo.query('Obbies', '_pageName=name, visits, month, year, thumbnail', {
			where = developers_where,
			orderBy = "visits DESC",
			limit = 1
		})

		if popular_data and popular_data[1] then
			most_popular_obby.name = popular_data[1].name
			most_popular_obby.image = popular_data[1].thumbnail
			most_popular_obby.visits = tonumber(popular_data[1].visits) or 0
			most_popular_obby.month = tostring(popular_data[1].month)
			most_popular_obby.year = tostring(popular_data[1].year)
		end

		local popular_data_for_contributed = mw.ext.cargo.query('Obbies', '_pageName=name, visits, month, year, thumbnail', {
			where = contributors_where,
			orderBy = "visits DESC",
			limit = 1
		})

		if popular_data_for_contributed and popular_data_for_contributed[1] then
			most_popular_obby_contributed.name = popular_data_for_contributed[1].name
			most_popular_obby_contributed.image = popular_data_for_contributed[1].thumbnail
			most_popular_obby_contributed.visits = tonumber(popular_data_for_contributed[1].visits) or 0
			most_popular_obby_contributed.month = tostring(popular_data_for_contributed[1].month)
			most_popular_obby_contributed.year = tostring(popular_data_for_contributed[1].year)
		end

		local recent_data = mw.ext.cargo.query('Obbies', '_pageName=name, visits, day, month, year, thumbnail', {
			where = developers_where,
			orderBy = "year DESC, month DESC, day DESC",
			limit = 1
		})

		if recent_data and recent_data[1] then
			most_recent_obby.name = recent_data[1].name
			most_recent_obby.image = recent_data[1].thumbnail
			most_recent_obby.visits = tonumber(recent_data[1].visits) or 0
			most_recent_obby.month = tostring(recent_data[1].month)
			most_recent_obby.year = tostring(recent_data[1].year)
		end

		--

		local popular_group_data = mw.ext.cargo.query('Studios', '_pageName=name, members, month, year, thumbnail', {
			where = developers_where,
			orderBy = "members DESC",
			limit = 1
		})

		if popular_group_data and popular_group_data[1] then
			most_popular_group.name = popular_group_data[1].name
			most_popular_group.image = popular_group_data[1].thumbnail
			most_popular_group.members = tonumber(popular_group_data[1].members) or 0
			most_popular_group.month = tostring(popular_group_data[1].month)
			most_popular_group.year = tostring(popular_group_data[1].year)
		end
	end

	--

	player_total_obbies += player_owned_obbies
	player_total_visits += player_owned_visits
	player_total_likes += player_owned_likes
	player_total_dislikes += player_owned_dislikes
	player_total_favorites += player_owned_favorites

	--

    test:renderImage( thumb )

	test:renderIndicator( {
		data = player_is_terminated and 'Terminated' or 'Active',
		color = player_is_terminated and 'red' or 'green',
		tooltip = player_is_terminated and 'This user is currently banned/terminated on Roblox.' or 'This user is considered active on Roblox.'
	} )

    test:renderHeader( {
		title = player_display_name,
		subtitle = player_user_name_raw
	} )

    -- test:renderSection( {
	-- 	title = 'Overview',
	-- 	col = 2,
	-- 	content = {
	-- 		test:renderItem( '', obby_levels_total and obby_levels and (obby_levels .. (obby_levels_total and ' <small>(of ' .. obby_levels_total .. ')</small>')) or obby_levels or ''),
	-- 		-- test:renderItem( 'Difficulties', obby_difficulties_total and obby_difficulties and (obby_difficulties .. (obby_difficulties_total and ' <small>(of ' .. obby_difficulties_total .. ')</small>')) or obby_difficulties or ''),
	-- 		-- test:renderItem( 'Towers', obby_towers_total and obby_towers and (obby_towers .. (obby_towers_total and ' <small>(of ' .. obby_towers_total .. ')</small>')) or obby_towers and obby_towers or ''),
	-- 		-- test:renderItem( 'Tier', '[[Tiers|'.. (obby_tier == '0' and '0 - Unrated/Unknown' or obby_tier).. ']]' ),
	-- 		-- test:renderItem( 'Avatar Type', obby_avatar_type )
	-- 	}
	-- } )

	test:renderSection( {
		title = 'Statistics',
		col = 2,
		content = {
			test:renderItem( 'Total Visits', get_comma_val(player_total_visits) .. '+ <ref name="statistics_data">Statistics are collected from every obby developed or contributed to by '.. (player_user_name_raw or ('@' .. current_username_clean)) .. ' that is stored in the Obby Wiki\'s database. Data may not be conclusive.</ref>'),
			test:renderItem( 'Obbies', '~' .. player_total_obbies .. ' <ref name="statistics_data" />'),
			test:renderItem( 'Total Rating', (player_total_likes + player_total_dislikes) > 0 and (math.floor((player_total_likes / (player_total_likes + player_total_dislikes)) * 1000) / 10) .. '% ( [[File:Likes.svg|12px|alt=Likes|link=]] ' .. get_comma_val(tostring(player_total_likes)) .. ' &nbsp; [[File:Dislikes.svg|12px|alt=Dislikes|link=]] ' .. get_comma_val(tostring(player_total_dislikes)) .. ')' or 'N/A'),
			test:renderItem( 'Total Favorites', get_comma_val(player_total_favorites) .. '+ <ref name="statistics_data" />'),
			-- test:renderItem( 'Peak CCU', obby_stats_peak_ccu .. '+' ),
			-- test:renderItem( 'Likes', obby_stats_likes .. '+' ),
		}
	} )

	test:renderSection( {
		title = 'Featured',
		col = 2,
		content = {
			test:renderItem( {
				label = 'Most Popular Obby',
				colspan = 2,
				data = test:renderGameCard(
					most_popular_obby.image,
					most_popular_obby.name,
					get_comma_val( tostring( most_popular_obby.visits or 0 ) ),
					month_by_index( tonumber( most_popular_obby.month ) ),
					most_popular_obby.year
				)
			} ),
			test:renderItem( {
				label = 'Most Recent Obby',
				colspan = 2,
				data = test:renderGameCard(
					most_recent_obby.image,
					most_recent_obby.name,
					get_comma_val( tostring( most_recent_obby.visits or 0 ) ),
					month_by_index( tonumber( most_recent_obby.month ) ),
					most_recent_obby.year
				)
			} ),
			-- test:renderItem( 'Peak CCU', obby_stats_peak_ccu .. '+' ),
			-- test:renderItem( 'Likes', obby_stats_likes .. '+' ),
		}
	} )

	test:renderSection( {
		title = 'Contributions',
		col = 2,
		content = {
			test:renderItem( 'Contributed Visits', get_comma_val(player_contributed_visits)),
			test:renderItem( 'Contributions', '~' .. player_contributed_obbies),
			test:renderItem( 'Contributed Rating', (player_contributed_likes + player_contributed_dislikes) > 0 and (math.floor((player_contributed_likes / (player_contributed_likes + player_contributed_dislikes)) * 1000) / 10) .. '% ( [[File:Likes.svg|12px|alt=Likes|link=]] ' .. get_comma_val(tostring(player_contributed_likes)) .. ' &nbsp; [[File:Dislikes.svg|12px|alt=Dislikes|link=]] ' .. get_comma_val(tostring(player_contributed_dislikes)) .. ')' or 'N/A'),
			test:renderItem( 'Contributed Favorites', get_comma_val(player_contributed_favorites) .. '+'),
			test:renderItem( {
				label = 'Most Popular Contribution',
				colspan = 2,
				data = test:renderGameCard(
					most_popular_obby_contributed.image,
					most_popular_obby_contributed.name,
					get_comma_val( tostring( most_popular_obby_contributed.visits or 0 ) ),
					month_by_index( tonumber( most_popular_obby_contributed.month ) ),
					most_popular_obby_contributed.year
				)
			} )
		}
	} )

	-- test:renderSection( {
	-- 	title = 'Featured Contributions',
	-- 	col = 2,
	-- 	content = {
			
	-- 	}
	-- } )

	local other_section = {}

	if player_creation_month and player_creation_year then
		table.insert(other_section, test:renderItem( 'Joined Roblox', player_creation_month .. ' ' .. player_creation_year ))
	end

	if most_popular_group.name ~= '' then
		table.insert(other_section, test:renderItem( 'Most Popular Group', `[[{most_popular_group.name}]] — {get_comma_val(tostring(most_popular_group.members))} members` ))
	end

	if #past_usernames > 0 then
		local preview_limit = 5
		local preview_items = {}
		local overflow_items = {}

		for idx, past_name in ipairs(past_usernames) do
			if idx <= preview_limit then
				table.insert(preview_items, '@' .. past_name)
			else
				table.insert(overflow_items, '@' .. past_name)
			end
		end

		local past_html = '<span class="ow-past-usernames-list">' .. mw.text.nowiki(table.concat(preview_items, ', ')) .. '</span><span class="ow-player-redirects-slot"></span>'

		if #overflow_items > 0 then
			local summary_tag = frame:extensionTag({
				name = 'summary',
				content = '+' .. tostring(#overflow_items) .. ' more',
				args = { class = 'ow-past-usernames-summary' },
			})

			local details_tag = frame:extensionTag({
				name = 'details',
				content = summary_tag .. '<span class="ow-past-usernames-overflow">' .. mw.text.nowiki(table.concat(overflow_items, ', ')) .. '</span>',
				args = { class = 'ow-past-usernames-details' },
			})

			past_html = past_html .. details_tag
		end

		table.insert(other_section, test:renderItem( {
			label = 'Past Usernames',
			colspan = 2,
			data = past_html,
		} ))
	end

    test:renderSection( {
		title = 'Other',
		col = 2,
		content = other_section
	} )

	local social_icons_wikitext = {}
	-- local platform_icons_wikitext = {}

	for i, v in pairs(smm) do
		if args[i] then
			local handle = args[i]
			local full_url = v.url .. handle

			local wikitext = string.format(
				'[%s [[File:%s|24px|link=|alt=%s|class=social-icon %s-social-icon]]]',
				full_url,
				v.icon,
				v.display .. ' icon',
				string.lower(v.display)
			)

			table.insert(social_icons_wikitext, wikitext)
		end
	end

	-- for _, i in pairs({'pc','tablet','phone','console','vr'}) do
	-- 	if args[i] then
	-- 		local wikitext = string.format(
	-- 			'[[File:%s|24px|alt=%s|class=platform-icon|link=]]',
	-- 			(
	-- 				i == 'pc' and
	-- 					'Platform Computer White Small.png'
	-- 				or i == 'tablet' and
	-- 					'Platform Tablet White Small.png'
	-- 				or i == 'phone' and
	-- 					'Platform Phone White Small.png'
	-- 				or i == 'console' and
	-- 					'Platform Console White Small.png'
	-- 				or i == 'vr' and
	-- 					'Platform VR White Small.png'
	-- 				or ''
	-- 			),
	-- 			i
	-- 		)

	-- 		table.insert(platform_icons_wikitext, wikitext)
	-- 	end
	-- end

	if #social_icons_wikitext > 0 then
		test:renderSection(
			{
				title = 'Presence',
				content = {
					test:renderItem(
						{
							label = 'Socials',
							plainlinks_enabled = true,

							data = table.concat(social_icons_wikitext, ' ')
						}
					)
				}
			}
		)
	end

	test:renderSection( {
		title = 'Advanced',
		col = 2,
		content = {
			test:renderItem( 'User ID', '<code>' .. (player_user_id == 1 and 'Unlisted' or tostring(player_user_id) or 'Unknown') .. '</code>' ),
			-- test:renderItem( 'Universe ID', tostring(universe_id) or 'Unknown' ),
		}
	} )

	local rendered = test:renderInfobox( nil, player_user_name )
	-- local parsed_month = month_by_index(tonumber(group_creation_year))

	local append_categories = {}

	-- if tonumber(obby_creation_year) >= 2008 and tonumber(obby_creation_year) <= os.date('*t').year+2 then
	-- 	table.insert(append_categories, '[[Category:' .. tostring(obby_creation_year) .. ']]')


	-- 	if parsed_month ~= 'N/A' then
	-- 		table.insert(append_categories, '[[Category:' .. parsed_month .. ' ' .. tostring(obby_creation_year) .. ']]')
	-- 	end
	-- end

	-- if parsed_month ~= 'N/A' then
	-- 	table.insert(append_categories, '[[Category:' .. parsed_month .. ']]')
	-- end

	table.insert(append_categories, '[[Category:' .. 'Player' .. ']]')
	-- TODO dynamically add categories for each role (e.g, Developer, Content Creator, etc.)

	local current_title = mw.title.getCurrentTitle()
	local canonical_page = current_title and current_title.prefixedText or ('@' .. current_username_clean)

	local default_sort = '{{DEFAULTSORT:' .. current_username_clean .. '}}'
	local display_title = '{{DISPLAYTITLE:@' .. current_username_clean .. '}}'

	local redirects_meta = ''
	if #past_usernames > 0 then
		redirects_meta = tostring(
			mw.html.create('span')
				:addClass('ow-player-redirects-meta')
				:css('display', 'none')
				:attr('data-canonical', canonical_page)
				:attr('data-username', current_username_clean)
				:attr('data-user-id', tostring(player_user_id))
				:attr('data-past-usernames', mw.text.jsonEncode(past_usernames))
		)
	end

	PlayerInfobox.store(frame, {
		username = current_username_clean,
		past_usernames = #past_usernames > 0 and table.concat(past_usernames, ',') or nil,
		display_name = player_display_name_raw,
		is_verified = player_is_verified,
		total_obbies = tonumber(player_total_obbies),
		total_visits = tonumber(player_total_visits),
		most_popular_obby = most_popular_obby.name,
		most_recent_obby = most_recent_obby.name,
		year = tonumber(player_creation_year),
		month = player_creation_month_num,
		day = tonumber(player_creation_day),
		user_id = tostring(player_user_id),
		image = thumb,
		headshot = args.headshot,
	})

    return frame:preprocess(default_sort .. display_title) .. rendered .. redirects_meta .. '\n' .. table.concat(append_categories, '\n')
end

return PlayerInfobox
