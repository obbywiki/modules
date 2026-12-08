--- @class AlsoBy

local p = {}

local navplate = require( 'Module:Navplate' )

local cargo = mw.ext.cargo

local function cargo_escape(str : string) : string
    return (str:gsub("'", "''"))
end

local function build_holds_clause(column : string, handles : { string }) : string
    local parts = {}
    for _, handle in ipairs(handles) do
        table.insert(parts, column .. " HOLDS '" .. cargo_escape(handle) .. "'")
    end
    if #parts == 1 then
        return parts[1]
    end
    return '(' .. table.concat(parts, ' OR ') .. ')'
end

local function build_eq_clause(column : string, handles : { string }) : string
    local parts = {}
    for _, handle in ipairs(handles) do
        table.insert(parts, column .. " = '" .. cargo_escape(handle) .. "'")
    end
    if #parts == 1 then
        return parts[1]
    end
    return '(' .. table.concat(parts, ' OR ') .. ')'
end

local function collect_user_handles(creator : string) : (string, { string })
    local username = mw.text.trim(string.sub(creator, 2))
    local canonical = username
    local handles : { string } = {}
    local seen : { [string]: boolean } = {}

    local function add_handle(name : any)
        if type(name) ~= 'string' then
            return
        end
        local cleaned = mw.text.trim(string.gsub(name, '^[@~]+', ''))
        if cleaned == '' then
            return
        end
        local lowered = string.lower(cleaned)
        if seen[lowered] then
            return
        end
        seen[lowered] = true
        table.insert(handles, '@' .. cleaned)
    end

    local escaped = cargo_escape(username)
    local ok, rows = pcall(cargo.query, 'Players', 'username, past_usernames', {
        where = "username = '" .. escaped .. "' OR past_usernames HOLDS '" .. escaped .. "'",
        limit = 1
    })

    if not (ok and rows and rows[1]) then
        local title = mw.title.new('@' .. username)
        local target = title and title.redirectTarget
        if target and type(target) == 'table' and target.text then
            local resolved = mw.text.trim(string.gsub(target.text, '^[@~]+', ''))
            if resolved ~= '' and resolved ~= username then
                canonical = resolved
                local resolved_ok, resolved_rows = pcall(cargo.query, 'Players', 'username, past_usernames', {
                    where = "username = '" .. cargo_escape(resolved) .. "'",
                    limit = 1
                })
                if resolved_ok and resolved_rows and resolved_rows[1] then
                    rows = resolved_rows
                    ok = true
                end
            end
        end
    end

    if ok and rows and rows[1] then
        local row = rows[1]
        if row.username and row.username ~= '' then
            canonical = row.username
            add_handle(row.username)
        end
        if type(row.past_usernames) == 'string' and row.past_usernames ~= '' then
            local count = 0
            for _, past in ipairs(string.split(row.past_usernames, ',')) do
                if count >= 25 then
                    break
                end
                add_handle(past)
                count += 1
            end
        end
    end

    add_handle(canonical)
    add_handle(username)

    return '@' .. canonical, handles
end

--- Collects the data from Cargo and renders the Navplate as a string.
---
--- @within AlsoBy
--- @private
--- @param creator string -- The name of the creator by @Username or GroupName
---
--- @return string -- Returns the render as a string.

local function render( creator : string ) : string
    if not creator or creator == '' then
        return ''
    end

    local is_likely_user = string.sub(creator, 1, 1) == '@'
    local display_creator = creator
    local user_handles : { string } = { creator }

    if is_likely_user then
        display_creator, user_handles = collect_user_handles(creator)
    end

    local developed_data = {}
    local contributed_data = {}

    local creator_is_data = cargo.query(
        'Obbies',
        '_pageName, name, subgenre',
        {
            where = is_likely_user and build_eq_clause('creator', user_handles) or ("creator = '" .. cargo_escape(creator) .. "'"),
            orderBy = "subgenre ASC, name ASC",
            limit = 500
        }
    )

    for _, v in ipairs(creator_is_data) do
        table.insert(developed_data, v)
    end

    if is_likely_user then
        local developers_held_data = mw.ext.cargo.query('Obbies', '_pageName, name, subgenre', {
            where = build_holds_clause('developers', user_handles),
            orderBy = "subgenre ASC, name ASC",
            limit = 500
        })

        for _, v in ipairs(developers_held_data) do
            local s = true

            for _, vv in pairs(developed_data) do
                if vv._pageName == v._pageName then
                    s = false

                    break
                end
            end

            if s then
                table.insert(developed_data, v)
            end
        end

        local contributors_held_data = mw.ext.cargo.query('Obbies', '_pageName, name, subgenre', {
            where = build_holds_clause('contributors', user_handles),
            orderBy = "subgenre ASC, name ASC",
            limit = 50
        })

        for _, v in ipairs(contributors_held_data) do
            local s = true

            for _, vv in pairs(developed_data) do
                if vv._pageName == v._pageName then
                    s = false

                    break
                end
            end

            if s then
                table.insert(contributed_data, v)
            end
        end
    end

    if not developed_data or #developed_data == 0 then
        return ''
    end

    local grouping = {}
    local subgenres = {}

    for _, row in ipairs( developed_data ) do
        local label = row.subgenre or 'Other'
        if not grouping[label] then
            grouping[label] = {}
            table.insert( subgenres, label )
        end
        local link = '[[' .. row._pageName .. '|' .. row.name .. ']]'
        table.insert( grouping[label], link )
    end

    local items = {}

    if is_likely_user then table.insert( items, { header = 'Developed or developed for' } ) end

    for _, label in ipairs( subgenres ) do
        table.insert( items, {
            label = label,
            pages = table.concat( grouping[label], '' )
        } )
    end

    if contributed_data and #contributed_data > 0 then
        if is_likely_user then table.insert( items, { header = 'Contributed to' } ) end

        grouping = {}
        subgenres = {}

         for _, row in ipairs( contributed_data ) do
            local label = row.subgenre or 'Other'
            if not grouping[label] then
                grouping[label] = {}
                table.insert( subgenres, label )
            end
            local link = '[[' .. row._pageName .. '|' .. row.name .. ']]'
            table.insert( grouping[label], link )
        end

        for _, label in ipairs( subgenres ) do
            table.insert( items, {
                label = label,
                pages = table.concat( grouping[label], '' )
            } )
        end
    end

    return navplate.fromData( { 
        title = '[[' .. display_creator .. ']]',
        subtitle = "Obbies also created by",
        id = 1,
        items = items
     } )
end

--- Wraps the render function
---
--- @within AlsoBy
--- @param frame frame
---
--- @return string
---
--- @tag invoked

function p.main( frame : frame ) : string
    local args = require( 'Module:Arguments' ).getArgs( frame )

    return render( args[1] )
end

return p