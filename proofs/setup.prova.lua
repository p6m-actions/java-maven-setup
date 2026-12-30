-- Proofs for scripts/java-maven-setup.sh and the steps in action.yml that run it.
--
-- Each proof runs one phase of the script in a scratch project. PATH holds only a directory of
-- fakes (mvn, java, wget, tar, sudo, as the proof asks) and a directory with the few real tools
-- the script and the fakes need (bash, head, cut), so a proof decides exactly what is installed.
-- Every fake appends one line to $FAKE_LOG: its own name, then its arguments, joined by the unit
-- separator (\31), so an argument with spaces stays one field.
--
-- SETUP_SCRIPT points the suite at another copy of the script (to see a proof go red against a
-- stub or a mutant).

local SCRIPT = os.getenv("SETUP_SCRIPT") or (prova.root .. "/scripts/java-maven-setup.sh")
local D = "docs/design/setup.md#"

-- One fake for every tool, told apart by the name it was called by.
--   FAKE_MVN_REPO       what `mvn help:evaluate` prints (the local repository)
--   FAKE_MVN_EVAL_EXIT  the exit code of `mvn help:evaluate` (default 0)
--   FAKE_EXIT           the exit code of any other command (default 0)
local FAKE = [=[#!/usr/bin/env bash
name="${0##*/}"
( IFS=$'\037'; printf '%s\n' "$name$IFS$*" ) >> "$FAKE_LOG"
case "$name:${1:-}" in
  mvn:help:evaluate|mvnw:help:evaluate)
    [ "${FAKE_MVN_EVAL_EXIT:-0}" = 0 ] || exit "$FAKE_MVN_EVAL_EXIT"
    printf '%s' "${FAKE_MVN_REPO:-}"
    ;;
  mvn:--version)
    printf 'Apache Maven 3.9.9 (8e8579a9e76f7d015ee5ec7bfcdc97d260186937)\nMaven home: /opt/maven\n'
    ;;
  mvnw:--version)
    printf 'Apache Maven 3.8.8 (4c87b05d9aedce574290d1acc98575ed5eb6cd39)\nMaven home: /wrapper\n'
    ;;
  java:-version)
    printf 'openjdk version "21.0.5" 2024-10-15 LTS\nOpenJDK Runtime Environment Temurin-21.0.5+11\n' >&2
    ;;
esac
exit "${FAKE_EXIT:-0}"
]=]

local function lines(s)
  local out = {}
  for l in (s or ""):gmatch("[^\n]+") do out[#out + 1] = l end
  return out
end

local function split(s, sep)
  local out = {}
  for field in (s .. sep):gmatch("(.-)" .. sep) do out[#out + 1] = field end
  return out
end

local function joined(list) return table.concat(list, " ") end

local function which(tool)
  local r = shell.run({ "bash", "-c", "command -v " .. tool }, { check = true })
  return (r.stdout:gsub("%s+$", ""))
end

-- A scratch project. fakes: the tools to put on PATH (default: mvn and java).
local worlds = 0
local function world(t, fakes)
  worlds = worlds + 1
  local root = t:tempdir("world" .. worlds)
  local w = {
    root = root, repo = root .. "/repo", bin = root .. "/bin", tools = root .. "/tools",
    home = root .. "/home", log = root .. "/calls.log", path_file = root .. "/github_path",
  }
  for _, d in ipairs({ w.repo, w.bin, w.tools, w.home }) do fs.mkdir(d) end
  for _, tool in ipairs({ "bash", "head", "cut" }) do
    shell.run({ "ln", "-s", which(tool), w.tools .. "/" .. tool }, { check = true })
  end
  for _, name in ipairs(fakes or { "mvn", "java" }) do
    fs.write(w.bin .. "/" .. name, FAKE)
    shell.run({ "chmod", "+x", w.bin .. "/" .. name }, { check = true })
  end
  fs.write(w.log, "")
  fs.write(w.path_file, "")

  -- A Maven wrapper in the project: the same fake, called as ./mvnw.
  function w.wrapper()
    fs.write(w.repo .. "/mvnw", FAKE)
    shell.run({ "chmod", "+x", w.repo .. "/mvnw" }, { check = true })
  end

  -- Run one phase. env: INPUT_* and FAKE_* overrides.
  function w.run(phase, env)
    local output = root .. "/github_output"
    fs.write(output, "")
    local e = {
      PATH = w.bin .. ":" .. w.tools,
      HOME = w.home,
      GITHUB_OUTPUT = output,
      GITHUB_PATH = w.path_file,
      FAKE_LOG = w.log,
    }
    for k, v in pairs(env or {}) do e[k] = v end
    local r = shell.run({ which("bash"), SCRIPT, phase }, { cwd = w.repo, env = e, merge_stderr = true, timeout = "30s" })
    local out = {}
    for _, l in ipairs(lines(fs.read(output))) do
      local k, v = l:match("^([%w_%-]+)=(.*)$")
      if k then out[k] = v end
    end
    return { code = r.code, log = r.stdout, out = out }
  end

  -- Every faked command so far, each a list: the tool's name, then its arguments.
  function w.calls()
    local out = {}
    for _, l in ipairs(lines(fs.read(w.log))) do out[#out + 1] = split(l, "\31") end
    return out
  end

  return w
end

local function opts(covers)
  return { requires = { "bash" }, covers = covers }
end

-- ── the steps ────────────────────────────────────────────────────────────────────────────────

prova.test("action.yml wires each step, in order, under its condition", opts({ D .. "steps-wired" }), function(t)
  local action = fs.read(prova.root .. "/action.yml")

  -- Every step, in order: the phase a bash step runs, or the action a step uses.
  local order, starts = {}, {}
  for i in action:gmatch("()\n    %- name:") do starts[#starts + 1] = i end
  starts[#starts + 1] = action:find("\nbranding:") or #action
  for n = 1, #starts - 1 do
    local step = action:sub(starts[n], starts[n + 1])
    local phase = step:match('java%-maven%-setup%.sh" ([%a%-]+)')
    local uses = step:match("uses: ([%w%-/]+)@")
    order[#order + 1] = phase or uses or "?"
  end
  t:expect(joined(order)):equals(
    "actions/setup-java maven cache-dir actions/cache dependencies java-version maven-version")

  for run in action:gmatch("run: ([^\n]+)") do
    t:expect(run, "a run line interpolates an expression"):never():contains("${{")
  end

  local function block(marker)
    local s = action:find(marker, 1, true)
    t:expect(s ~= nil, "found " .. marker):is_true()
    local start = 1
    for i in action:gmatch("()    %- name:") do
      if i < s then start = i end
    end
    local stop = action:find("\n    %- name:", s) or #action
    return action:sub(start, stop)
  end
  local function phase(p) return block('java-maven-setup.sh" ' .. p .. "\n") end

  t:expect(phase("maven")):contains("if: inputs.maven-version != ''")
  t:expect(phase("maven")):contains("INPUT_MAVEN_VERSION: ${{ inputs.maven-version }}")
  t:expect(phase("cache-dir")):contains("id: maven-cache-dir")
  t:expect(phase("dependencies")):contains("if: inputs.install-dependencies == 'true'")
  t:expect(phase("java-version")):contains("id: java-version-output")
  t:expect(phase("maven-version")):contains("id: maven-version-output")
  for _, p in ipairs({ "cache-dir", "java-version", "maven-version" }) do
    t:expect(phase(p), p .. " runs unconditionally"):never():contains("if:")
  end

  local cache = block("uses: actions/cache@")
  t:expect(cache):contains("id: maven-cache")
  t:expect(cache):contains("if: inputs.cache == 'true'")
  t:expect(cache):contains("path: ${{ steps.maven-cache-dir.outputs.dir }}")

  t:expect(action):contains("value: ${{ steps.maven-cache-dir.outputs.maven-cache-dir }}")
  t:expect(action):contains("value: ${{ steps.java-version-output.outputs.java-version }}")
  t:expect(action):contains("value: ${{ steps.maven-version-output.outputs.maven-version }}")
  t:expect(action):contains("value: ${{ steps.maven-cache.outputs.cache-hit }}")
end)

-- ── installing Maven ─────────────────────────────────────────────────────────────────────────

prova.test("a pinned Maven is downloaded, extracted, moved to /opt/maven and put on PATH", opts({ D .. "maven-installed" }), function(t)
  local w = world(t, { "wget", "tar", "sudo" })
  local r = w.run("maven", { INPUT_MAVEN_VERSION = "3.9.6" })
  t:expect(r.code, r.log):equals(0)
  local calls = w.calls()
  t:expect(#calls):equals(3)
  t:expect(calls[1]):equals({ "wget", "-q",
    "https://archive.apache.org/dist/maven/maven-3/3.9.6/binaries/apache-maven-3.9.6-bin.tar.gz" })
  t:expect(calls[2]):equals({ "tar", "-xzf", "apache-maven-3.9.6-bin.tar.gz" })
  t:expect(calls[3]):equals({ "sudo", "mv", "apache-maven-3.9.6", "/opt/maven" })
  t:expect(fs.read(w.path_file)):equals("/opt/maven/bin\n")
end)

prova.test("a failed download fails the step before anything is installed", opts({ D .. "maven-installed" }), function(t)
  local w = world(t, { "wget", "tar", "sudo" })
  local r = w.run("maven", { INPUT_MAVEN_VERSION = "9.9.9", FAKE_EXIT = "8" })
  t:expect(r.code):equals(8)
  t:expect(#w.calls(), "only wget ran"):equals(1)
  t:expect(fs.read(w.path_file)):equals("")
end)

prova.test("maven-version is text, never shell code", opts({ D .. "maven-version-is-data" }), function(t)
  local w = world(t, { "wget", "tar", "sudo" })
  local marker = w.root .. "/pwned"
  local version = "3.9.6 $(echo x > " .. marker .. ")"
  local r = w.run("maven", { INPUT_MAVEN_VERSION = version })
  t:expect(r.code, r.log):equals(0)
  t:expect(fs.exists(marker), "maven-version ran as shell code"):is_false()
  t:expect(w.calls()[3]):equals({ "sudo", "mv", "apache-maven-" .. version, "/opt/maven" })
end)

-- ── the Maven cache directory ────────────────────────────────────────────────────────────────

prova.test("with mvn on PATH the cache directory is Maven's local repository", opts({ D .. "cache-dir-from-maven" }), function(t)
  local w = world(t)
  local r = w.run("cache-dir", { FAKE_MVN_REPO = "/data/m2/repo" })
  t:expect(r.code, r.log):equals(0)
  t:expect(w.calls()[1]):equals({ "mvn", "help:evaluate", "-Dexpression=settings.localRepository", "-q", "-DforceStdout" })
  t:expect(r.out.dir):equals("/data/m2/repo")
  t:expect(r.out["maven-cache-dir"]):equals("/data/m2/repo")
end)

prova.test("without mvn, or when it fails, the cache directory is ~/.m2/repository", opts({ D .. "cache-dir-default" }), function(t)
  local w = world(t, { "java" })
  local r = w.run("cache-dir", {})
  t:expect(r.code, r.log):equals(0)
  t:expect(r.out.dir):equals(w.home .. "/.m2/repository")
  t:expect(r.out["maven-cache-dir"]):equals(w.home .. "/.m2/repository")
  t:expect(#w.calls(), "no mvn to ask"):equals(0)

  local w2 = world(t)
  local r2 = w2.run("cache-dir", { FAKE_MVN_EVAL_EXIT = "1" })
  t:expect(r2.code, r2.log):equals(0)
  t:expect(r2.out.dir):equals(w2.home .. "/.m2/repository")
end)

-- ── dependencies ─────────────────────────────────────────────────────────────────────────────

prova.test("a pom.xml resolves with mvn, ahead of a wrapper", opts({ D .. "dependencies-resolved" }), function(t)
  local w = world(t)
  fs.write(w.repo .. "/pom.xml", "<project/>\n")
  w.wrapper()
  local r = w.run("dependencies", {})
  t:expect(r.code, r.log):equals(0)
  local calls = w.calls()
  t:expect(#calls):equals(1)
  t:expect(calls[1]):equals({ "mvn", "dependency:resolve", "-B", "-q" })
end)

prova.test("without a pom.xml a wrapper resolves", opts({ D .. "dependencies-resolved" }), function(t)
  local w = world(t)
  w.wrapper()
  local r = w.run("dependencies", {})
  t:expect(r.code, r.log):equals(0)
  t:expect(w.calls()[1]):equals({ "mvnw", "dependency:resolve", "-B", "-q" })
end)

prova.test("with neither, resolution is skipped", opts({ D .. "dependencies-resolved" }), function(t)
  local w = world(t)
  local r = w.run("dependencies", {})
  t:expect(r.code, r.log):equals(0)
  t:expect(r.log):contains("No pom.xml or Maven wrapper found, skipping dependency installation")
  t:expect(#w.calls()):equals(0)
end)

prova.test("a failing resolve fails the step", opts({ D .. "dependencies-resolved" }), function(t)
  local w = world(t)
  fs.write(w.repo .. "/pom.xml", "<project/>\n")
  t:expect(w.run("dependencies", { FAKE_EXIT = "1" }).code):equals(1)
end)

-- ── outputs ──────────────────────────────────────────────────────────────────────────────────

prova.test("java-version is the quoted version on java -version's first line", opts({ D .. "java-version-output" }), function(t)
  local w = world(t)
  local r = w.run("java-version", {})
  t:expect(r.code, r.log):equals(0)
  t:expect(w.calls()[1]):equals({ "java", "-version" })
  t:expect(r.out["java-version"]):equals("21.0.5")
end)

prova.test("maven-version comes from mvn, then the wrapper, else not-installed", opts({ D .. "maven-version-output" }), function(t)
  local w = world(t)
  w.wrapper()
  local r = w.run("maven-version", {})
  t:expect(r.code, r.log):equals(0)
  t:expect(r.out["maven-version"], "mvn on PATH wins"):equals("3.9.9")

  local w2 = world(t, { "java" })
  w2.wrapper()
  t:expect(w2.run("maven-version", {}).out["maven-version"], "the wrapper"):equals("3.8.8")
  t:expect(w2.calls()[1]):equals({ "mvnw", "--version" })

  local w3 = world(t, { "java" })
  t:expect(w3.run("maven-version", {}).out["maven-version"]):equals("not-installed")
end)
