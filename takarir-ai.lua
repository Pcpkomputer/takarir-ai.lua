--[[
  Takarir AI: Translate to Indonesian
  Aegisub Automation 4 (Lua 5.1) Macro

  Translates dialogue lines directly from the Aegisub subtitle grid into
  natural, idiomatic Indonesian using the local `agy` CLI (with optional
  Gemini REST API fallback via `curl`).
]]

script_name = "Takarir AI: Translate to Indonesian"
script_description = "Translate ASS dialogue lines to natural Indonesian using Takarir AI (agy CLI or Gemini API)"
script_author = "Takarir AI"
script_version = "1.0.0"

local IS_WINDOWS = package.config:sub(1, 1) == "\\"

local DEFAULT_BATCH_SIZE = 70
local MIN_BATCH_SIZE = 20
local MAX_BATCH_SIZE = 80
local MAX_ATTEMPTS = 3
local GEMINI_API_URL = "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent"

local MODELS = {
  "gemini-4-neon-low",
  "gemini-4-neon-medium",
  "gemini-4-carbon-low",
  "gemini-4-hydrogen-low",
}

local NON_DIALOGUE_STYLES = {
  signs = true,
  sign = true,
  romaji = true,
  kanji = true,
  op = true,
  ed = true,
}

--------------------------------------------------------------------------------
-- Pure-Lua 5.1 JSON Encoder & Decoder (zero external dependencies)
--------------------------------------------------------------------------------

local JSON_NULL = {}

local function json_is_array(t)
  local count = 0
  local max_idx = 0
  for k, _ in pairs(t) do
    if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then
      return false, 0
    end
    if k > max_idx then
      max_idx = k
    end
    count = count + 1
  end
  return count == max_idx, max_idx
end

local function json_escape_str(s)
  local out = { '"' }
  for i = 1, #s do
    local c = s:sub(i, i)
    local b = string.byte(c)
    if c == '"' then
      out[#out + 1] = '\\"'
    elseif c == "\\" then
      out[#out + 1] = "\\\\"
    elseif c == "\b" then
      out[#out + 1] = "\\b"
    elseif c == "\f" then
      out[#out + 1] = "\\f"
    elseif c == "\n" then
      out[#out + 1] = "\\n"
    elseif c == "\r" then
      out[#out + 1] = "\\r"
    elseif c == "\t" then
      out[#out + 1] = "\\t"
    elseif b < 32 then
      out[#out + 1] = string.format("\\u%04x", b)
    else
      out[#out + 1] = c
    end
  end
  out[#out + 1] = '"'
  return table.concat(out)
end

local function json_encode(val)
  if val == nil or val == JSON_NULL then
    return "null"
  end
  local t = type(val)
  if t == "boolean" then
    return val and "true" or "false"
  elseif t == "number" then
    if val ~= val or val == math.huge or val == -math.huge then
      error("Cannot encode non-finite number to JSON")
    end
    return tostring(val)
  elseif t == "string" then
    return json_escape_str(val)
  elseif t == "table" then
    local is_arr, max_idx = json_is_array(val)
    if is_arr then
      local parts = {}
      for i = 1, max_idx do
        parts[i] = json_encode(val[i])
      end
      return "[" .. table.concat(parts, ",") .. "]"
    else
      local parts = {}
      for k, v in pairs(val) do
        if type(k) ~= "string" then
          error("JSON object keys must be strings, got " .. type(k))
        end
        parts[#parts + 1] = json_escape_str(k) .. ":" .. json_encode(v)
      end
      return "{" .. table.concat(parts, ",") .. "}"
    end
  else
    error("Unsupported type for JSON encoding: " .. t)
  end
end

local function codepoint_to_utf8(cp)
  if cp < 0x80 then
    return string.char(cp)
  elseif cp < 0x800 then
    local b1 = 0xC0 + math.floor(cp / 64)
    local b2 = 0x80 + (cp % 64)
    return string.char(b1, b2)
  elseif cp < 0x10000 then
    local b1 = 0xE0 + math.floor(cp / 4096)
    local b2 = 0x80 + (math.floor(cp / 64) % 64)
    local b3 = 0x80 + (cp % 64)
    return string.char(b1, b2, b3)
  elseif cp <= 0x10FFFF then
    local b1 = 0xF0 + math.floor(cp / 262144)
    local b2 = 0x80 + (math.floor(cp / 4096) % 64)
    local b3 = 0x80 + (math.floor(cp / 64) % 64)
    local b4 = 0x80 + (cp % 64)
    return string.char(b1, b2, b3, b4)
  end
  error("Invalid Unicode codepoint: " .. tostring(cp))
end

local function json_decode(str)
  if type(str) ~= "string" then
    error("JSON input must be a string")
  end

  local len = #str
  local pos = 1

  local function skip_ws()
    while pos <= len do
      local b = str:byte(pos)
      if b == 32 or b == 9 or b == 10 or b == 13 then
        pos = pos + 1
      else
        break
      end
    end
  end

  local parse_value

  local function parse_string()
    pos = pos + 1 -- skip opening quote
    local out = {}
    while pos <= len do
      local c = str:sub(pos, pos)
      if c == '"' then
        pos = pos + 1
        return table.concat(out)
      elseif c == "\\" then
        pos = pos + 1
        if pos > len then
          error("Unterminated escape sequence in JSON string")
        end
        local esc = str:sub(pos, pos)
        if esc == '"' then
          out[#out + 1] = '"'
          pos = pos + 1
        elseif esc == "\\" then
          out[#out + 1] = "\\"
          pos = pos + 1
        elseif esc == "/" then
          out[#out + 1] = "/"
          pos = pos + 1
        elseif esc == "b" then
          out[#out + 1] = "\b"
          pos = pos + 1
        elseif esc == "f" then
          out[#out + 1] = "\f"
          pos = pos + 1
        elseif esc == "n" then
          out[#out + 1] = "\n"
          pos = pos + 1
        elseif esc == "r" then
          out[#out + 1] = "\r"
          pos = pos + 1
        elseif esc == "t" then
          out[#out + 1] = "\t"
          pos = pos + 1
        elseif esc == "u" then
          local hex = str:sub(pos + 1, pos + 4)
          if #hex < 4 or not hex:match("^[0-9a-fA-F]+$") then
            error("Invalid \\uXXXX escape at position " .. pos)
          end
          local cp = tonumber(hex, 16)
          pos = pos + 5
          -- Handle UTF-16 surrogate pair
          if cp >= 0xD800 and cp <= 0xDBFF and str:sub(pos, pos + 1) == "\\u" then
            local hex2 = str:sub(pos + 2, pos + 5)
            if #hex2 == 4 and hex2:match("^[0-9a-fA-F]+$") then
              local cp2 = tonumber(hex2, 16)
              if cp2 >= 0xDC00 and cp2 <= 0xDFFF then
                cp = 0x10000 + (cp - 0xD800) * 1024 + (cp2 - 0xDC00)
                pos = pos + 6
              end
            end
          end
          out[#out + 1] = codepoint_to_utf8(cp)
        else
          error("Invalid escape character '\\" .. esc .. "' at position " .. pos)
        end
      else
        local b = string.byte(c)
        if b < 32 then
          error("Unescaped control character in JSON string at position " .. pos)
        end
        out[#out + 1] = c
        pos = pos + 1
      end
    end
    error("Unterminated JSON string")
  end

  local function parse_number()
    local start = pos
    local num_str = str:match("^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
    if not num_str or num_str == "" then
      error("Invalid JSON number at position " .. start)
    end
    local val = tonumber(num_str)
    if not val then
      error("Invalid JSON number '" .. num_str .. "' at position " .. start)
    end
    pos = pos + #num_str
    return val
  end

  local function parse_array()
    pos = pos + 1 -- skip '['
    local arr = {}
    skip_ws()
    if pos <= len and str:sub(pos, pos) == "]" then
      pos = pos + 1
      return arr
    end
    while true do
      skip_ws()
      arr[#arr + 1] = parse_value()
      skip_ws()
      if pos > len then
        error("Unterminated JSON array")
      end
      local ch = str:sub(pos, pos)
      if ch == "]" then
        pos = pos + 1
        return arr
      elseif ch == "," then
        pos = pos + 1
      else
        error("Expected ',' or ']' in JSON array at position " .. pos)
      end
    end
  end

  local function parse_object()
    pos = pos + 1 -- skip '{'
    local obj = {}
    skip_ws()
    if pos <= len and str:sub(pos, pos) == "}" then
      pos = pos + 1
      return obj
    end
    while true do
      skip_ws()
      if pos > len or str:sub(pos, pos) ~= '"' then
        error("Expected string key in JSON object at position " .. pos)
      end
      local key = parse_string()
      skip_ws()
      if pos > len or str:sub(pos, pos) ~= ":" then
        error("Expected ':' after key in JSON object at position " .. pos)
      end
      pos = pos + 1
      skip_ws()
      local val = parse_value()
      if val ~= JSON_NULL then
        obj[key] = val
      end
      skip_ws()
      if pos > len then
        error("Unterminated JSON object")
      end
      local ch = str:sub(pos, pos)
      if ch == "}" then
        pos = pos + 1
        return obj
      elseif ch == "," then
        pos = pos + 1
      else
        error("Expected ',' or '}' in JSON object at position " .. pos)
      end
    end
  end

  parse_value = function()
    skip_ws()
    if pos > len then
      error("Unexpected end of JSON input")
    end
    local ch = str:sub(pos, pos)
    if ch == '"' then
      return parse_string()
    elseif ch == "{" then
      return parse_object()
    elseif ch == "[" then
      return parse_array()
    elseif ch == "t" and str:sub(pos, pos + 3) == "true" then
      pos = pos + 4
      return true
    elseif ch == "f" and str:sub(pos, pos + 4) == "false" then
      pos = pos + 5
      return false
    elseif ch == "n" and str:sub(pos, pos + 3) == "null" then
      pos = pos + 4
      return JSON_NULL
    elseif ch == "-" or (ch >= "0" and ch <= "9") then
      return parse_number()
    else
      error("Unexpected character '" .. ch .. "' at position " .. pos)
    end
  end

  local result = parse_value()
  skip_ws()
  if pos <= len then
    error("Trailing characters after JSON value at position " .. pos)
  end
  return result
end

--------------------------------------------------------------------------------
-- Shell & File Helpers
--------------------------------------------------------------------------------

local function trim(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function win_quote(s)
  return '"' .. tostring(s):gsub('"', '\\"') .. '"'
end

local function cmd_quote(s)
  if IS_WINDOWS then
    return win_quote(s)
  end
  return shell_quote(s)
end

local function ps_single_quote(s)
  return "'" .. tostring(s):gsub("'", "''") .. "'"
end

local function make_temp_file()
  local tmp = os.tmpname()
  if IS_WINDOWS and tmp:sub(1, 1) == "\\" then
    local temp_dir = os.getenv("TEMP") or os.getenv("TMP") or ""
    if temp_dir ~= "" then
      temp_dir = temp_dir:gsub("\\+$", "")
      tmp = temp_dir .. tmp
    end
  end
  return tmp
end

local function read_file_all(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local content = f:read("*a")
  f:close()
  return content
end

local function write_file_all(path, content)
  local f, err = io.open(path, "wb")
  if not f then
    error("Failed to open temp file '" .. path .. "': " .. tostring(err))
  end
  f:write(content)
  f:close()
end

local function exec_capture(cmd)
  local out_path = make_temp_file()
  local err_path = make_temp_file()
  local full_cmd = cmd .. " > " .. cmd_quote(out_path) .. " 2> " .. cmd_quote(err_path)
  local rc = os.execute(full_cmd)
  local ok = (rc == true or rc == 0)
  local stdout = read_file_all(out_path) or ""
  local stderr = read_file_all(err_path) or ""
  os.remove(out_path)
  os.remove(err_path)
  return ok, stdout, stderr, rc
end

local function is_executable(path)
  if not path or path == "" then
    return false
  end
  if IS_WINDOWS then
    local f = io.open(path, "rb")
    if f then
      f:close()
      return true
    end
    return false
  end
  local rc = os.execute("test -x " .. shell_quote(path))
  return rc == true or rc == 0
end

local function find_agy()
  local which_cmd = IS_WINDOWS and "where agy" or "which agy"
  local ok, out = exec_capture(which_cmd)
  if ok then
    for line in out:gmatch("[^\r\n]+") do
      local p = trim(line)
      if p ~= "" and is_executable(p) then
        return p
      end
    end
  end

  local candidates = {}
  if IS_WINDOWS then
    local local_appdata = os.getenv("LOCALAPPDATA") or ""
    local appdata = os.getenv("APPDATA") or ""
    local userprofile = os.getenv("USERPROFILE") or ""
    if local_appdata ~= "" then
      candidates[#candidates + 1] = local_appdata .. "\\Programs\\agy\\agy.exe"
      candidates[#candidates + 1] = local_appdata .. "\\agy\\agy.exe"
    end
    if appdata ~= "" then
      candidates[#candidates + 1] = appdata .. "\\npm\\agy.cmd"
    end
    if userprofile ~= "" then
      candidates[#candidates + 1] = userprofile .. "\\.local\\bin\\agy.exe"
      candidates[#candidates + 1] = userprofile .. "\\.local\\bin\\agy.cmd"
    end
  else
    local home = os.getenv("HOME") or ""
    candidates[#candidates + 1] = "/opt/homebrew/bin/agy"
    candidates[#candidates + 1] = "/usr/local/bin/agy"
    if home ~= "" then
      candidates[#candidates + 1] = home .. "/.local/bin/agy"
    end
  end

  for _, path in ipairs(candidates) do
    if is_executable(path) then
      return path
    end
  end

  return nil
end

--------------------------------------------------------------------------------
-- Prompt, Backend Invocation & Response Validation
--------------------------------------------------------------------------------

local function build_prompt(batch)
  local payload = {}
  for i, item in ipairs(batch) do
    payload[i] = {
      id = item.id,
      speaker = item.speaker or "",
      text = item.text,
    }
  end

  local lines = {
    "You are a professional anime and media subtitle translator.",
    "Translate each item's \"text\" field into natural, idiomatic Indonesian suited for anime/media viewers.",
    "",
    "Strict rules:",
    "1. Respect the \"speaker\" field for pronoun and honorific consistency (e.g. aku/kau or gue/lo for casual/peers vs saya/Anda for formal/strangers, consistent per character).",
    "2. Preserve exact \"id\" values, exact item order, and exact array length.",
    "3. Preserve ALL ASS override tags (such as {\\i1}, {\\i0}, {\\b1}, {\\pos(...)}, {\\an8}, etc.), inline {comments}, and \\N line breaks exactly as they appear.",
    "4. Do NOT translate speaker names or add explanations.",
    "5. Output ONLY a raw JSON array of objects with the exact shape: [{\"id\": number, \"text\": string}].",
    "6. Do NOT wrap the output in markdown code fences (no ```json or ```) and do NOT include any text before or after the JSON array.",
    "",
    "Input JSON:",
    json_encode(payload),
  }
  return table.concat(lines, "\n")
end

local function call_agy(agy_path, model, prompt)
  local prompt_file = make_temp_file()
  write_file_all(prompt_file, prompt)

  local cmd
  if IS_WINDOWS then
    local ps_script = table.concat({
      "[Console]::OutputEncoding = [System.Text.Encoding]::UTF8",
      "$prompt = [System.IO.File]::ReadAllText(" .. ps_single_quote(prompt_file) .. ", [System.Text.Encoding]::UTF8)",
      "& " .. ps_single_quote(agy_path) .. " --model " .. ps_single_quote(model) .. " -p $prompt --output-format text --disable-slash-commands",
    }, "; ")
    cmd = "powershell -NoProfile -ExecutionPolicy Bypass -Command " .. win_quote(ps_script)
  else
    cmd = shell_quote(agy_path)
      .. " --model " .. shell_quote(model)
      .. " -p \"$(cat " .. shell_quote(prompt_file) .. ")\""
      .. " --output-format text --disable-slash-commands"
  end

  local ok, stdout, stderr, rc = exec_capture(cmd)
  os.remove(prompt_file)

  if not ok then
    local detail = trim(stderr) ~= "" and trim(stderr) or trim(stdout)
    if detail == "" then
      detail = "exit code " .. tostring(rc)
    end
    error("agy failed: " .. detail)
  end

  local res = trim(stdout)
  if res == "" then
    error("agy returned an empty response")
  end
  return res
end

local function call_gemini_api(api_key, prompt)
  local payload_obj = {
    contents = {
      {
        parts = {
          { text = prompt },
        },
      },
    },
    generationConfig = {
      responseMimeType = "application/json",
    },
  }

  local payload_file = make_temp_file()
  write_file_all(payload_file, json_encode(payload_obj))

  local curl_bin = IS_WINDOWS and "curl.exe" or "curl"
  local url = GEMINI_API_URL .. "?key=" .. api_key
  local cmd = curl_bin
    .. " -sS -w " .. cmd_quote("\\n%{http_code}")
    .. " -X POST -H " .. cmd_quote("Content-Type: application/json")
    .. " -d " .. cmd_quote("@" .. payload_file)
    .. " " .. cmd_quote(url)

  local ok, stdout, stderr, rc = exec_capture(cmd)
  os.remove(payload_file)

  if not ok then
    local detail = trim(stderr) ~= "" and trim(stderr) or ("exit code " .. tostring(rc))
    error("curl failed: " .. detail)
  end

  local body, status_str = stdout:match("^(.*)\n(%d%d%d)%s*$")
  if not body then
    error("Unexpected response from Gemini API")
  end

  local status = tonumber(status_str) or 0
  if status < 200 or status >= 300 then
    error("Gemini API HTTP " .. tostring(status) .. ": " .. trim(body))
  end

  local decoded = json_decode(body)
  local text = decoded
    and decoded.candidates
    and decoded.candidates[1]
    and decoded.candidates[1].content
    and decoded.candidates[1].content.parts
    and decoded.candidates[1].content.parts[1]
    and decoded.candidates[1].content.parts[1].text

  if type(text) ~= "string" or trim(text) == "" then
    error("Gemini API returned an empty response")
  end

  return trim(text)
end

local function invoke_backend(agy_path, model, api_key, prompt)
  local errors = {}

  if agy_path then
    local ok, res = pcall(call_agy, agy_path, model, prompt)
    if ok then
      return res
    end
    errors[#errors + 1] = tostring(res)
  else
    errors[#errors + 1] = "agy binary not found"
  end

  if api_key and trim(api_key) ~= "" then
    local ok, res = pcall(call_gemini_api, trim(api_key), prompt)
    if ok then
      return res
    end
    errors[#errors + 1] = tostring(res)
  end

  error(table.concat(errors, " | "))
end

local function parse_json_response(raw_text)
  local cleaned = trim(tostring(raw_text or ""))

  -- Strip leading/trailing markdown code fences if present
  local inner = cleaned:match("^```[jJ][sS][oO][nN]?%s*\n?(.-)\n?```%s*$")
    or cleaned:match("^```%s*\n?(.-)\n?```%s*$")
  if inner then
    cleaned = trim(inner)
  end

  local ok, parsed = pcall(json_decode, cleaned)
  if ok then
    return parsed
  end

  -- Fallback: extract substring from first '[' to last ']'
  local first_bracket = cleaned:find("[", 1, true)
  local last_bracket = cleaned:match(".*()%]", 1)
  if first_bracket and last_bracket and last_bracket > first_bracket then
    local slice = cleaned:sub(first_bracket, last_bracket)
    local ok2, parsed2 = pcall(json_decode, slice)
    if ok2 then
      return parsed2
    end
  end

  error("Model response is not valid JSON")
end

local function validate_batch_result(parsed, batch)
  if type(parsed) ~= "table" then
    error("Parsed response is not a JSON array")
  end
  local is_arr, arr_len = json_is_array(parsed)
  if not is_arr then
    error("Parsed response is not a JSON array")
  end
  if arr_len ~= #batch then
    error(string.format("Batch length mismatch: expected %d, got %d", #batch, arr_len))
  end

  local results = {}
  for idx = 1, #batch do
    local expected_id = batch[idx].id
    local item = parsed[idx]
    if type(item) ~= "table" then
      error(string.format("Item at index %d is not an object", idx))
    end
    if item.id ~= expected_id then
      error(string.format("ID mismatch at index %d: expected %d, got %s", idx, expected_id, tostring(item.id)))
    end
    if type(item.text) ~= "string" then
      error(string.format("Invalid text at index %d (id %d)", idx, expected_id))
    end
    results[idx] = {
      id = item.id,
      text = item.text,
      sub_idx = batch[idx].sub_idx,
    }
  end
  return results
end

local function translate_batch(agy_path, model, api_key, batch)
  local prompt = build_prompt(batch)
  local last_err = "Unknown error"

  for attempt = 1, MAX_ATTEMPTS do
    local ok, result = pcall(function()
      local raw = invoke_backend(agy_path, model, api_key, prompt)
      local parsed = parse_json_response(raw)
      return validate_batch_result(parsed, batch)
    end)
    if ok then
      return result
    end
    last_err = tostring(result)
  end

  error(string.format("Batch translation failed after %d attempts: %s", MAX_ATTEMPTS, last_err))
end

--------------------------------------------------------------------------------
-- Aegisub Macro Entry Point
--------------------------------------------------------------------------------

local function show_message(title_or_msg)
  aegisub.dialog.display({
    { class = "label", label = title_or_msg, x = 0, y = 0, width = 1, height = 1 },
  }, { "OK" })
end

local function is_drawing_line(text)
  return text:match("{[^}]*\\p1[^}]*}") ~= nil
end

local function run_takarir_ai(subtitles, selected_lines, active_line)
  local selected_set = {}
  local selected_count = 0
  for _, idx in ipairs(selected_lines or {}) do
    selected_set[idx] = true
    selected_count = selected_count + 1
  end

  local eligible = {}
  local style_order = {}
  local style_counts = {}

  for i = 1, #subtitles do
    local line = subtitles[i]
    if line.class == "dialogue" and not line.comment then
      local text = line.text or ""
      if not is_drawing_line(text) then
        local style = line.style or "Default"
        if not style_counts[style] then
          style_counts[style] = 0
          style_order[#style_order + 1] = style
        end
        style_counts[style] = style_counts[style] + 1
        eligible[#eligible + 1] = {
          sub_idx = i,
          id = i,
          speaker = line.actor or "",
          style = style,
          text = text,
        }
      end
    end
  end

  if #eligible == 0 then
    show_message("No eligible dialogue lines found in the current subtitle file.")
    return
  end

  local agy_path = find_agy()
  local env_api_key = os.getenv("GEMINI_API_KEY") or ""

  local scope_all = "All eligible lines"
  local scope_selected = string.format("Selected lines only (%d)", selected_count)
  local default_scope = (selected_count > 1) and scope_selected or scope_all

  local dialog = {}
  local y = 0

  dialog[#dialog + 1] = {
    class = "label",
    label = string.format("Backend: %s", agy_path and ("agy (" .. agy_path .. ")") or "agy not found (will use GEMINI_API_KEY if provided)"),
    x = 0, y = y, width = 2, height = 1,
  }
  y = y + 1

  dialog[#dialog + 1] = {
    class = "label",
    label = "Scope:",
    x = 0, y = y, width = 1, height = 1,
  }
  dialog[#dialog + 1] = {
    class = "dropdown",
    name = "scope",
    items = { scope_all, scope_selected },
    value = default_scope,
    x = 1, y = y, width = 1, height = 1,
  }
  y = y + 1

  dialog[#dialog + 1] = {
    class = "label",
    label = "Model (agy):",
    x = 0, y = y, width = 1, height = 1,
  }
  dialog[#dialog + 1] = {
    class = "dropdown",
    name = "model",
    items = MODELS,
    value = MODELS[1],
    x = 1, y = y, width = 1, height = 1,
  }
  y = y + 1

  dialog[#dialog + 1] = {
    class = "label",
    label = "Batch size (20-80):",
    x = 0, y = y, width = 1, height = 1,
  }
  dialog[#dialog + 1] = {
    class = "intedit",
    name = "batch_size",
    value = DEFAULT_BATCH_SIZE,
    min = MIN_BATCH_SIZE,
    max = MAX_BATCH_SIZE,
    x = 1, y = y, width = 1, height = 1,
  }
  y = y + 1

  dialog[#dialog + 1] = {
    class = "label",
    label = "GEMINI_API_KEY (optional fallback):",
    x = 0, y = y, width = 1, height = 1,
  }
  dialog[#dialog + 1] = {
    class = "edit",
    name = "api_key",
    value = env_api_key,
    x = 1, y = y, width = 1, height = 1,
  }
  y = y + 1

  dialog[#dialog + 1] = {
    class = "label",
    label = "Styles to translate:",
    x = 0, y = y, width = 2, height = 1,
  }
  y = y + 1

  for idx, style_name in ipairs(style_order) do
    local count = style_counts[style_name]
    local default_checked = not NON_DIALOGUE_STYLES[style_name:lower()]
    dialog[#dialog + 1] = {
      class = "checkbox",
      name = "style_" .. idx,
      label = string.format("%s (%d %s)", style_name, count, count == 1 and "line" or "lines"),
      value = default_checked,
      x = 0, y = y, width = 2, height = 1,
    }
    y = y + 1
  end

  local btn, res = aegisub.dialog.display(dialog, { "Translate", "Cancel" })
  if btn ~= "Translate" then
    return
  end

  local selected_styles = {}
  for idx, style_name in ipairs(style_order) do
    if res["style_" .. idx] then
      selected_styles[style_name] = true
    end
  end

  local use_selection = (res.scope == scope_selected)
  local queue = {}
  for _, item in ipairs(eligible) do
    if selected_styles[item.style] then
      if not use_selection or selected_set[item.sub_idx] then
        queue[#queue + 1] = item
      end
    end
  end

  if #queue == 0 then
    show_message("No lines matched the selected scope and styles.")
    return
  end

  local api_key = trim(res.api_key or "")
  if not agy_path and api_key == "" then
    show_message("Cannot translate: `agy` CLI was not found and no GEMINI_API_KEY was provided.")
    return
  end

  local batch_size = tonumber(res.batch_size) or DEFAULT_BATCH_SIZE
  if batch_size < MIN_BATCH_SIZE then batch_size = MIN_BATCH_SIZE end
  if batch_size > MAX_BATCH_SIZE then batch_size = MAX_BATCH_SIZE end

  local batches = {}
  for start_idx = 1, #queue, batch_size do
    local batch = {}
    local end_idx = math.min(start_idx + batch_size - 1, #queue)
    for j = start_idx, end_idx do
      batch[#batch + 1] = queue[j]
    end
    batches[#batches + 1] = batch
  end

  local total_batches = #batches
  local all_results = {}

  if aegisub.progress.title then
    aegisub.progress.title(script_name)
  end

  for batch_idx = 1, total_batches do
    if aegisub.progress.is_cancelled() then
      return
    end

    local batch = batches[batch_idx]
    aegisub.progress.task(string.format("Translating batch %d/%d (%d lines)...", batch_idx, total_batches, #batch))
    aegisub.progress.set(((batch_idx - 1) / total_batches) * 100)

    local ok, batch_results_or_err = pcall(
      translate_batch,
      agy_path,
      res.model or MODELS[1],
      api_key,
      batch
    )

    if not ok then
      show_message(string.format("Translation failed at batch %d/%d:\n\n%s", batch_idx, total_batches, tostring(batch_results_or_err)))
      return
    end

    for _, item in ipairs(batch_results_or_err) do
      all_results[#all_results + 1] = item
    end

    if aegisub.progress.is_cancelled() then
      return
    end

    aegisub.progress.set((batch_idx / total_batches) * 100)
  end

  for _, item in ipairs(all_results) do
    local line = subtitles[item.sub_idx]
    line.text = item.text
    subtitles[item.sub_idx] = line
  end

  aegisub.set_undo_point(script_name)
end

aegisub.register_macro(script_name, script_description, run_takarir_ai)
