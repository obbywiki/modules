local p = {}

local months_full = { 'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December' }

local PLACEHOLDER_THUMB = 'Standard11placeholder.webp'

local function get_comma_val(num)
	local formatted = tostring(num or 0)
	while true do
		local k
		formatted, k = string.gsub(formatted, '^(-?%d+)(%d%d%d)', '%1,%2')
		if k == 0 then
			break
		end
	end
	return formatted
end

local function ordinal(day)
	local n = tonumber(day)
	if not n then
		return ''
	end
	local mod100 = n % 100
	if mod100 >= 11 and mod100 <= 13 then
		return n .. 'th'
	end
	local mod10 = n % 10
	if mod10 == 1 then
		return n .. 'st'
	elseif mod10 == 2 then
		return n .. 'nd'
	elseif mod10 == 3 then
		return n .. 'rd'
	end
	return n .. 'th'
end

local function normalize_thumbnail(thumbnail)
	if type(thumbnail) ~= 'string' or thumbnail == '' then
		return PLACEHOLDER_THUMB
	end
	local parts = mw.text.split(thumbnail, ':', true)
	if #parts > 1 then
		table.remove(parts, 1)
		return table.concat(parts, ':')
	end
	return thumbnail
end

local function query_month_obbies(target_year, month_name)
	local month_index = table.find(months_full, month_name)
	return mw.ext.cargo.query(
		'Obbies',
		'_pageName=name, visits, subgenre, creator, developers, day, thumbnail',
		{
			where = "month='" .. tostring(month_index) .. "' AND year='" .. target_year .. "'",
			orderBy = 'visits DESC',
			limit = 500,
		}
	)
end

local function parse_name_list(raw)
	if type(raw) == 'table' then
		local names = {}
		for _, part in ipairs(raw) do
			local name = mw.text.trim(tostring(part or ''))
			if name ~= '' then
				table.insert(names, name)
			end
		end
		return names
	end

	if type(raw) ~= 'string' or raw == '' then
		return {}
	end

	local names = {}
	for _, part in ipairs(mw.text.split(raw, ',')) do
		local name = mw.text.trim(part)
		if name ~= '' then
			table.insert(names, name)
		end
	end
	return names
end

local function credit_developer(by_developer, name, visits, brand)
	if not name or name == '' then
		return
	end

	local entry = by_developer[name]
	if entry then
		entry.count += 1
		entry.visits += visits
	else
		entry = { count = 1, visits = visits, brands = {} }
		by_developer[name] = entry
	end

	if brand and brand ~= '' and brand ~= name then
		entry.brands[brand] = true
	end
end

local function aggregate_month(month_data)
	local by_subgenre = {}
	local by_developer = {}
	local total_visits = 0
	local most_popular = { name = '', visits = 0, creator = '', day = 0, thumbnail = '' }
	local top_three = {}

	for _, row in ipairs(month_data) do
		local visits = tonumber(row.visits) or 0
		total_visits += visits

		if #top_three < 3 then
			table.insert(top_three, {
				name = row.name,
				visits = visits,
				creator = row.creator or '',
				day = tonumber(row.day) or 0,
				thumbnail = row.thumbnail or '',
				subgenre = row.subgenre or '',
			})
		end

		if row.subgenre and row.subgenre ~= '' then
			local entry = by_subgenre[row.subgenre]
			if entry then
				entry.count += 1
				entry.visits += visits
				if visits > entry.mpo_visits then
					entry.mpo_visits = visits
					entry.mpo = row.name
				end
			else
				by_subgenre[row.subgenre] = {
					count = 1,
					visits = visits,
					mpo_visits = visits,
					mpo = row.name,
				}
			end
		end

		-- prefer individual developers listed on the page, then fall back to `creator` (studio/brand, sometimes an individual) when no developers field is set.
		local developers = parse_name_list(row.developers)
		local brand = row.creator or ''
		if #developers > 0 then
			local credited = {}

			for _, developer in ipairs(developers) do
				if not credited[developer] then
					credited[developer] = true
					credit_developer(by_developer, developer, visits, brand)
				end
			end
		elseif brand ~= '' then
			credit_developer(by_developer, brand, visits, nil)
		end

		if row.name and visits > most_popular.visits then
			most_popular = {
				name = row.name,
				visits = visits,
				creator = row.creator or '',
				day = tonumber(row.day) or 0,
				thumbnail = row.thumbnail or '',
			}
		end
	end

	local top_subgenre = nil
	local most_visited_subgenre = nil
	local subgenre_count = 0

	for name, entry in pairs(by_subgenre) do
		subgenre_count += 1
		if not top_subgenre or entry.count > top_subgenre.count then
			top_subgenre = { name = name, count = entry.count }
		end
		if not most_visited_subgenre or entry.visits > most_visited_subgenre.visits then
			most_visited_subgenre = { name = name, visits = entry.visits }
		end
	end

	local developer_list = {}
	for name, entry in pairs(by_developer) do
		local brands = {}
		for brand_name in pairs(entry.brands) do
			table.insert(brands, brand_name)
		end
		table.sort(brands)

		table.insert(developer_list, {
			name = name,
			count = entry.count,
			visits = entry.visits,
			brands = brands,
		})
	end

	table.sort(developer_list, function(a, b)
		if a.count ~= b.count then
			return a.count > b.count
		end
		return a.visits > b.visits
	end)

	local top_creators = {}
	local has_repeats = false
	for _, developer in ipairs(developer_list) do
		if developer.count >= 2 then
			has_repeats = true
			break
		end
	end

	if has_repeats then
		for _, developer in ipairs(developer_list) do
			if developer.count >= 2 and #top_creators < 3 then
				table.insert(top_creators, developer)
			end
		end
	elseif #developer_list > 0 then
		table.insert(top_creators, developer_list[1])
	end

	return {
		release_count = #month_data,
		total_visits = total_visits,
		most_popular = most_popular,
		by_subgenre = by_subgenre,
		top_subgenre = top_subgenre,
		most_visited_subgenre = most_visited_subgenre,
		subgenre_count = subgenre_count,
		top_creators = top_creators,
		top_three = top_three,
	}
end

local function render_statsbar(frame, stats)
	local args = {
		label1 = 'Obbies released',
		data1 = tostring(stats.release_count),
		label2 = 'Total visits',
		data2 = get_comma_val(stats.total_visits),
	}

	if stats.top_subgenre then
		args.label3 = 'Top sub-genre'
		args.data3 = `[[{stats.top_subgenre.name}]]`
		args.desc3 = `{stats.top_subgenre.count} release{stats.top_subgenre.count == 1 and '' or 's'}`
	else
		args.label3 = 'Top sub-genre'
		args.data3 = '—'
	end

	local popular = stats.most_popular
	if popular.name ~= '' then
		args.label4 = 'Most popular'
		args.data4 = `[[{popular.name}]]`
		args.desc4 = `{get_comma_val(popular.visits)} visits`
	else
		args.label4 = 'Most popular'
		args.data4 = '—'
	end

	return frame:expandTemplate{
		title = 'Statsbar',
		args = args,
	}
end

local function render_heatmap(frame, target_year, month_name)
	return frame:expandTemplate{
		title = 'Heatmap',
		args = {
			scope = 'month',
			year = tostring(target_year),
			month = month_name,
			context = 'year',
			mode = 'releases',
		},
	}
end

local function render_top_releases(top_three)
	if not top_three or #top_three == 0 then
		return nil
	end

	local grid = mw.html.create('div'):addClass('ow-month-summary__top')

	for _, obby in ipairs(top_three) do
		local card = grid:tag('div'):addClass('ow-month-summary__release')

		local thumb_name = normalize_thumbnail(obby.thumbnail)
		card:tag('div')
			:addClass('ow-month-summary__release-thumb')
			:wikitext(`[[File:{thumb_name}|320px|alt={obby.name}|link=]]`)

		local meta = card:tag('div'):addClass('ow-month-summary__release-meta')

		if obby.subgenre and obby.subgenre ~= '' then
			meta:tag('span')
				:addClass('ow-month-summary__release-tag')
				:wikitext(obby.subgenre)
		else
			meta:tag('span'):addClass('ow-month-summary__release-tag-spacer')
		end

		meta:tag('span')
			:addClass('ow-month-summary__release-visits')
			:wikitext(get_comma_val(obby.visits))

		card:tag('span')
			:addClass('ow-month-summary__release-link')
			:wikitext(`[[{obby.name}]]`)
	end

	return grid
end

local function cargo_escape(value)
	return tostring(value or ''):gsub("'", "''")
end

local function lookup_creator_profile(creator_name)
	if not creator_name or creator_name == '' then
		return nil
	end

	local is_user = string.sub(creator_name, 1, 1) == '@'

	if is_user then
		local username = string.sub(creator_name, 2)
		local escaped = cargo_escape(username)
		local fields = '_pageName=page, username, display_name, headshot, image, total_visits, total_obbies, most_popular_obby'
		local ok, rows = pcall(mw.ext.cargo.query, 'Players', fields, {
			where = "username='" .. escaped .. "' OR past_usernames HOLDS '" .. escaped .. "'",
			limit = 1,
		})

		if not ok then
			rows = mw.ext.cargo.query( 'Players', fields, {
				where = "username='" .. escaped .. "'",
				limit = 1,
			} )
		end

		if not (rows and rows[1]) then
			local title = mw.title.new('@' .. username)
			local target = title and title.redirectTarget

			if target and type(target) == 'table' and target.text then
				local resolved = mw.text.trim(string.gsub(target.text, '^[@~]+', ''))

				if resolved ~= '' and resolved ~= username then
					rows = mw.ext.cargo.query( 'Players', fields, {
						where = "username='" .. cargo_escape(resolved) .. "'",
						limit = 1,
					} )
				end
			end
		end

		if rows and rows[1] then
			local row = rows[1]

			return {
				kind = 'player',
				page = row.page or creator_name,
				display_name = row.display_name or username,
				handle = '@' .. (row.username or username),
				avatar = normalize_thumbnail(row.headshot or row.image),
				total_visits = tonumber(row.total_visits) or 0,
				total_obbies = tonumber(row.total_obbies) or 0,
				most_popular_obby = row.most_popular_obby or '',
				has_page = true,
			}
		end

		return {
			kind = 'player',
			page = creator_name,
			display_name = username,
			handle = creator_name,
			avatar = PLACEHOLDER_THUMB,
			has_page = false,
		}
	end

	local escaped = cargo_escape(creator_name)
	local studio_rows = mw.ext.cargo.query( 'Studios', '_pageName=page, name, thumbnail, members, total_obbies, owner', {
			where = "_pageName='" .. escaped .. "' OR name='" .. escaped .. "'",
			limit = 1,
		}
	)
	if studio_rows and studio_rows[1] then
		local row = studio_rows[1]
		return {
			kind = 'studio',
			page = row.page or creator_name,
			display_name = row.name or creator_name,
			handle = 'Studio',
			avatar = normalize_thumbnail(row.thumbnail),
			members = tonumber(row.members) or 0,
			total_obbies = tonumber(row.total_obbies) or 0,
			owner = row.owner or '',
			has_page = true,
		}
	end

	return {
		kind = 'unknown',
		page = creator_name,
		display_name = creator_name,
		handle = '',
		avatar = PLACEHOLDER_THUMB,
		has_page = false,
	}
end

local function render_top_creators(top_creators)
	if not top_creators or #top_creators == 0 then
		return nil
	end

	local grid = mw.html.create('div'):addClass('ow-month-summary__creators')

	for _, creator in ipairs(top_creators) do
		local profile = lookup_creator_profile(creator.name)
		local card = grid:tag('div')
			:addClass('ow-month-summary__creator')
			:addClass('ow-month-summary__creator--' .. profile.kind)

		if profile.has_page then
			card:addClass('ow-month-summary__creator--has-page')
		end

		local top = card:tag('div'):addClass('ow-month-summary__creator-top')

		local avatar = top:tag('div'):addClass('ow-month-summary__creator-avatar')
		avatar:wikitext(`[[File:{profile.avatar}|64px|alt={profile.display_name}|link=]]`)

		local info = top:tag('div'):addClass('ow-month-summary__creator-info')
		info:tag('div')
			:addClass('ow-month-summary__creator-name')
			:wikitext(profile.display_name)

		if profile.handle ~= '' then
			info:tag('div')
				:addClass('ow-month-summary__creator-handle')
				:wikitext(profile.handle)
		end

		card:tag('div')
			:addClass('ow-month-summary__creator-month')
			:wikitext(
				`{creator.count} release{creator.count == 1 and '' or 's'} this month · {get_comma_val(creator.visits)} visits`
			)

		local extras = card:tag('div'):addClass('ow-month-summary__creator-extras')

		if creator.brands and #creator.brands > 0 then
			local brand_links = {}
			for _, brand in ipairs(creator.brands) do
				table.insert(brand_links, `[[{brand}]]`)
			end
			extras:tag('div')
				:addClass('ow-month-summary__creator-extra')
				:wikitext(
					`via {table.concat(brand_links, ', ')}`
				)
		end

		if profile.kind == 'player' and profile.has_page then
			if profile.total_visits > 0 then
				extras:tag('div')
					:addClass('ow-month-summary__creator-extra')
					:wikitext(`{get_comma_val(profile.total_visits)}+ career visits`)
			end
			if profile.most_popular_obby and profile.most_popular_obby ~= '' then
				extras:tag('div')
					:addClass('ow-month-summary__creator-extra')
					:wikitext(`Best known for [[{profile.most_popular_obby}]]`)
			end
		elseif profile.kind == 'studio' and profile.has_page then
			if profile.members > 0 then
				extras:tag('div')
					:addClass('ow-month-summary__creator-extra')
					:wikitext(`{get_comma_val(profile.members)} members`)
			end
			if profile.total_obbies > 0 then
				extras:tag('div')
					:addClass('ow-month-summary__creator-extra')
					:wikitext(`{profile.total_obbies} documented obb{profile.total_obbies == 1 and 'y' or 'ies'}`)
			end
		elseif not profile.has_page then
			extras:tag('div')
				:addClass('ow-month-summary__creator-extra')
				:addClass('ow-month-summary__creator-extra--muted')
				:wikitext('No wiki page yet')
		end

		card:tag('span')
			:addClass('ow-month-summary__creator-link')
			:wikitext(`[[{profile.page}]]`)
	end

	return grid
end

local function render_subgenre_intro(stats, month_name, target_year)
	if stats.subgenre_count == 0 or not stats.top_subgenre or not stats.most_visited_subgenre then
		return `No sub-genre breakdown available for {month_name} {target_year}.`
	end

	local most_frequent = stats.top_subgenre
	local most_popular = stats.most_visited_subgenre
	local also = most_frequent.name == most_popular.name and 'also' or ''

	return `This month saw {stats.subgenre_count} {stats.subgenre_count == 1 and 'sub-genre' or 'different sub-genres'} with the most frequent sub-genre of {month_name} {target_year} being the [[{most_frequent.name}]] sub-genre with a total of {most_frequent.count} {most_frequent.count == 1 and 'obby' or 'obbies'} in that sub-genre released with-in the month. The sub-genre that received the most visits was {also} the [[{most_popular.name}]] sub-genre with a total of '''{get_comma_val(most_popular.visits)} visits''' between all obbies in that sub-genre of the month. See the full list below:`
end

local function render_subgenre_table(by_subgenre)
	local table_el = mw.html.create('table')
		:addClass('wikitable sortable plainlinks')
		:addClass('mw-collapsible mw-made-collapsible wikitable--fluid')
		:addClass('ow-month-summary__table')

	local header = table_el:tag('tr')
	header:tag('th'):wikitext('Sub-genre')
	header:tag('th'):wikitext('Total')
	header:tag('th'):wikitext('Visits')
	header:tag('th'):wikitext('Most popular obby')

	for name, entry in pairs(by_subgenre) do
		local row = table_el:tag('tr')
		row:tag('td'):wikitext(`[[{name}]]`)
		row:tag('td'):wikitext(tostring(entry.count))
		row:tag('td'):wikitext(get_comma_val(entry.visits))
		row:tag('td'):wikitext(`[[{entry.mpo}]] ({get_comma_val(entry.mpo_visits)} visits)`)
	end

	return table_el
end

local function wrap_section(title, ...)
	local section = mw.html.create('div'):addClass('ow-month-summary__section')
	section:tag('h2')
		:addClass('ow-month-summary__heading')
		:wikitext(title)

	for _, child in ipairs({ ... }) do
		if child then
			section:node(child)
		end
	end

	return section
end

function p.draw(frame)
	local args = frame:getParent().args
	local target_year = args[1] or os.date('%Y')
	local current_month_name = args[2] or ''

	if not target_year or not current_month_name or not table.find(months_full, current_month_name) then
		return 'Error: Either an invalid year or an invalid month was provided to the MonthSummary template.'
	end

	if not mw.ext.cargo or not mw.ext.cargo.query then
		return 'Error'
	end

	local month_data = query_month_obbies(target_year, current_month_name)

	--

	local root = mw.html.create('div'):addClass('ow-month-summary')

	local summary_section = root:tag('div'):addClass('ow-month-summary__section')
	summary_section:tag('h1')
		:addClass('ow-month-summary__heading')
		:wikitext(`Summary for {current_month_name} {target_year}`)

	--

	if not month_data or #month_data == 0 then
		return tostring(root) .. '\nNo relevant data for this month to display.'
	end

	local stats = aggregate_month(month_data)
	local styles = frame:extensionTag('templatestyles', '', {
		src = 'Template:MonthSummary/styles.css',
	})

	local popular = stats.most_popular
	local single_release = stats.release_count == 1
	local day_note = ''
	if popular.day ~= 0 then
		day_note = ` that was released on the {ordinal(popular.day)} of {current_month_name}`
	end

	local summary_line =
		`There {single_release and 'was' or 'were'} {stats.release_count} {single_release and 'obby' or 'obbies'} released in {current_month_name} of {target_year}, with the most popular obby released being [[{popular.name}]] by [[{popular.creator}]] with '''{get_comma_val(popular.visits)} visits'''{day_note}.`

	--

	summary_section:tag('p')
		:addClass('ow-month-summary__intro')
		:wikitext(summary_line)

	root:wikitext(render_statsbar(frame, stats))

	local top_releases = render_top_releases(stats.top_three)
	if top_releases then
		root:node(wrap_section('Top releases', top_releases))
	end

	local top_creators = render_top_creators(stats.top_creators)
	if top_creators then
		root:node(wrap_section('Most active developers', top_creators))
	end

	local subgenre_intro = mw.html.create('p')
		:addClass('ow-month-summary__intro')
		:wikitext(render_subgenre_intro(stats, current_month_name, target_year))

	root:node(wrap_section(
		'Releases by Sub-genre',
		subgenre_intro,
		render_subgenre_table(stats.by_subgenre)
	))

	local frequency_intro = mw.html.create('p')
		:addClass('ow-month-summary__intro')
		:wikitext('View the frequency of releases in this month compared to other months of the year.')

	local heatmap = render_heatmap(frame, target_year, current_month_name)
	root:node(wrap_section('Release frequency', frequency_intro, heatmap))

	return styles .. tostring(root) .. ' __NOEDITSECTION__'
end

return p
