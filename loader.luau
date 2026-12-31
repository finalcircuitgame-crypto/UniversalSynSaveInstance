--[[
    Universal Syn Save Instance - GUI Loader v1.13.9
    Forces fresh HTTP requests with unique URLs and no-cache request headers,
    validates the downloaded source, and reports fetch/compile/runtime errors.

    Usage:
        local HttpService = game:GetService("HttpService")
        local cacheBust = HttpService:GenerateGUID(false)
        loadstring(game:HttpGet(
            "https://raw.githubusercontent.com/finalcircuitgame-crypto/UniversalSynSaveInstance/main/loader.luau?_ussi_nocache=" .. cacheBust
        ))()
]]

local BASE_URL = "https://raw.githubusercontent.com/finalcircuitgame-crypto/UniversalSynSaveInstance/"
local CDN_BASE_URL = "https://cdn.jsdelivr.net/gh/finalcircuitgame-crypto/UniversalSynSaveInstance@"
local MAIN_URL = BASE_URL .. "main/saveinstance-gui.luau"
local CDN_MAIN_URL = CDN_BASE_URL .. "main/saveinstance-gui.luau"

-- Stable pinned fallback in case the main branch is temporarily unavailable.
local FALLBACK_REF = "727b6f55e96e430d16a2d0b98430ac58c40911ac"
local FALLBACK_URL = BASE_URL .. FALLBACK_REF .. "/saveinstance-gui.luau"
local CDN_FALLBACK_URL = CDN_BASE_URL .. FALLBACK_REF .. "/saveinstance-gui.luau"

-- Reject cached or stale GUI copies that predate the ETA IsA() fix.
local MIN_VERSION = { 1, 14, 4 }
local MIN_VERSION_TEXT = "v1.14.4"

local function log(message)
    print("[USSI Loader] " .. tostring(message))
end

local function reportError(stage, message)
    warn("[USSI Loader] " .. stage .. " failed: " .. tostring(message))
end

local function parseVersion(version)
    local major, minor, patch = tostring(version):match("^v?(%d+)%.(%d+)%.(%d+)$")
    if not major then return nil end
    return { tonumber(major), tonumber(minor), tonumber(patch) }
end

local function versionAtLeast(version, minimum)
    local parsed = parseVersion(version)
    if not parsed then return false end

    for index = 1, 3 do
        if parsed[index] > minimum[index] then return true end
        if parsed[index] < minimum[index] then return false end
    end
    return true
end

local HttpService = game:GetService("HttpService")

local function newCacheToken()
    -- GUIDs make each request URL different, even when the loader is run
    -- multiple times in the same second.
    local ok, guid = pcall(function()
        return HttpService:GenerateGUID(false)
    end)
    if ok and type(guid) == "string" then
        return guid
    end

    return tostring(os.time())
        .. "-"
        .. tostring(os.clock()):gsub("%.", "")
        .. "-"
        .. tostring(math.random(100000, 999999))
end

local function appendCacheToken(url)
    local separator = url:find("?", 1, true) and "&" or "?"
    return url .. separator .. "_ussi_nocache=" .. newCacheToken()
end

local function getFreshSource(url)
    local requestUrl = appendCacheToken(url)
    local noCacheHeaders = {
        ["Cache-Control"] = "no-cache, no-store, max-age=0",
        ["Pragma"] = "no-cache",
        ["Expires"] = "0",
    }

    -- Prefer the executor's request API so cache-control headers can be sent.
    -- Fall back to HttpGet with a unique URL if request/http_request is absent
    -- or unsupported by the executor.
    local requestFunction
    if type(request) == "function" then
        requestFunction = request
    elseif type(http_request) == "function" then
        requestFunction = http_request
    end

    if requestFunction then
        local ok, response = pcall(requestFunction, {
            Url = requestUrl,
            Method = "GET",
            Headers = noCacheHeaders,
        })

        if ok and type(response) == "table" then
            local statusCode = tonumber(response.StatusCode or response.StatusCodeValue)
            local body = response.Body
            if (not statusCode or (statusCode >= 200 and statusCode < 300))
                and type(body) == "string"
                and #body > 0 then
                return body
            end
        end
    end

    return game:HttpGet(requestUrl)
end

local function validateGuiSource(source)
    if type(source) ~= "string" or #source < 1000 then
        return nil, "response was empty or incomplete"
    end

    local trimmed = source:match("^%s*(.*)$") or source
    -- Only inspect the beginning: valid Luau can contain HTML signatures
    -- as string literals in its own response-validation code.
    if trimmed:sub(1, 1) == "<" then
        return nil, "server returned HTML/error content instead of Luau"
    end

    local version = source:match('local GUI_VERSION%s*=%s*"([^"]+)"')
    if not version then
        return nil, "missing GUI version marker"
    end
    if not versionAtLeast(version, MIN_VERSION) then
        return nil, "stale GUI " .. version .. "; expected " .. MIN_VERSION_TEXT .. " or newer"
    end
    if not source:find("USSI_Executor_GUI", 1, true) then
        return nil, "response does not look like the USSI GUI"
    end

    return version
end

local function download(urls)
    local lastError = "no download attempt completed"

    for _, candidate in ipairs(urls) do
        for attempt = 1, 3 do
            local ok, source = pcall(getFreshSource, candidate)
            if ok then
                local version, validationError = validateGuiSource(source)
                if version then
                    return source, version
                end
                lastError = validationError
            else
                lastError = tostring(source)
            end

            if attempt < 3 then
                task.wait(0.4 * attempt)
            end
        end
    end

    return nil, lastError
end

if type(loadstring) ~= "function" then
    reportError("Environment check", "loadstring is unavailable in this executor.")
    return
end

log("Checking for the latest GUI...")

local source, version = download({ MAIN_URL, CDN_MAIN_URL })
if not source then
    local mainError = version
    log("Main branch unavailable (" .. tostring(mainError) .. "); trying the pinned fallback.")
    source, version = download({ FALLBACK_URL, CDN_FALLBACK_URL })
end

if not source then
    reportError("Download", version)
    return
end

log("Downloaded GUI " .. version .. ". Compiling...")

local chunk, compileError = loadstring(source, "@USSI_GUI_" .. version)
if type(chunk) ~= "function" then
    reportError("Compile", compileError or "loadstring did not return a function.")
    return
end

local ran, runtimeError = pcall(chunk)
if not ran then
    reportError("Execution", runtimeError)
    return
end

log("GUI " .. version .. " executed successfully.")
