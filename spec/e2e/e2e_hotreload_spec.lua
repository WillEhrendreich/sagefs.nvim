-- spec/e2e/e2e_hotreload_spec.lua — E2E tests for hot reload detection
-- Runs against a real SageFs daemon with the MultiFile sample project.
-- Usage: nvim --headless --clean -u NONE -l spec/e2e/e2e_hotreload_spec.lua

local script_dir = debug.getinfo(1, "S").source:match("@(.*[/\\])")
package.path = script_dir .. "?.lua;" .. package.path

local H = require("e2e_harness")

H.run_suite({
  name = "Hot Reload",
  sample = "MultiFile",
  port = 47753,

  fn = function(sagefs, temp, handle)

    -- 2026-12-10 correction for installed SageFs 0.6.1023: the harness daemon starts bare
    -- (--no-resume), so it has no session and /exec answers 404. Create the fixture's project
    -- session first (the pattern e2e_debug_spec.lua already uses), then run the original cases.
    H.describe("project session", function()
      H.it("creates the session and it reaches Ready", function()
        local fsproj = H.find_fsproj(temp.project)
        local resp = H.http_post("/api/sessions/create", vim.fn.json_encode({
          projectSelection = "these", projects = { fsproj }, workingDirectory = temp.project,
        }), handle.port)
        H.assert_eq(200, resp.status, "create session: " .. resp.body)
        local ready = H.wait_for(function()
          local r = H.http_get("/api/sessions", handle.port)
          local ok, decoded = pcall(vim.fn.json_decode, r.body)
          if not ok or type(decoded) ~= "table" then return false end
          for _, s in ipairs(decoded.sessions or {}) do
            if s.status == "Ready" then return true end
          end
          return false
        end, 120000, 1000)
        H.assert_truthy(ready, "the project session reached Ready")
      end)
    end)

    H.describe("initial eval with project modules", function()
      H.it("can use Domain types", function()
        local code = 'open Domain;; let t = { Celsius = 100.0 };;'
        local resp = H.eval(code, handle.port)
        H.assert_eq(200, resp.status, "exec status")
        H.assert_contains(resp.body, "100", "should see 100.0")
      end)

      H.it("can use Logic functions", function()
        local code = 'open Domain;; open Logic;; let f = toFahrenheit { Celsius = 100.0 };;'
        local resp = H.eval(code, handle.port)
        H.assert_eq(200, resp.status, "exec status")
        H.assert_contains(resp.body, "212", "100C = 212F")
      end)

      H.it("can use Api functions", function()
        local code = 'open Domain;; open Api;; let s = formatTemperature { Celsius = 0.0 } Fahrenheit;;'
        local resp = H.eval(code, handle.port)
        H.assert_eq(200, resp.status, "exec status")
        H.assert_contains(resp.body, "32", "0C = 32F")
      end)
    end)

    H.describe("file modification detection", function()
      H.it("detects when a source file is modified", function()
        -- Read the original Domain.fs (use forward slashes for cross-platform)
        local domain_path = temp.project .. "/Domain.fs"
        local original = vim.fn.readfile(domain_path)

        -- Modify Domain.fs — add a new type
        local modified = vim.deepcopy(original)
        table.insert(modified, "")
        table.insert(modified, "type Pressure = { Pascals: float }")

        vim.fn.writefile(modified, domain_path)

        -- Give file watcher time to detect + hot reload
        vim.wait(5000, function() return false end)

        -- Try to use the new type (may or may not work depending on hot reload timing)
        local resp = H.eval('open Domain;; let p = { Pascals = 101325.0 };;', handle.port)

        -- Whether this succeeds depends on whether hot reload has processed yet
        -- The key assertion is that we didn't crash the daemon
        H.assert_eq(200, resp.status, "daemon should still be responsive after file change")

        -- Restore original file
        vim.fn.writefile(original, domain_path)
      end)
    end)

    H.describe("eval after file change", function()
      H.it("can still eval after hot reload cycle", function()
        -- Simple eval to verify daemon is still healthy
        local resp = H.eval("1 + 1;;", handle.port)
        H.assert_eq(200, resp.status, "exec status after hot reload")
        H.assert_contains(resp.body, "2", "1 + 1 = 2")
      end)
    end)

  end,
})

H.report()
