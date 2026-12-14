-- Swift と Xcode
-- xcodebuild.nvim は ft = "swift" で読み込む。ほかの言語のデバッグで読み込まないよう、dap の設定から直接は require しない
local function setup_dap(dap)
  if not package.loaded["xcodebuild"] then
    return
  end
  local xcodebuild_dap = require("xcodebuild.integrations.dap")
  xcodebuild_dap.setup()
  vim.keymap.set("n", "<leader>dd", xcodebuild_dap.build_and_debug, { desc = "Build & Debug" })
  vim.keymap.set("n", "<leader>dr", xcodebuild_dap.debug_without_build, { desc = "Debug Without Building" })
  vim.keymap.set("n", "<leader>dt", xcodebuild_dap.debug_tests, { desc = "Debug Tests" })
  vim.keymap.set("n", "<leader>dT", xcodebuild_dap.debug_class_tests, { desc = "Debug Class Tests" })
  vim.keymap.set("n", "<leader>b", xcodebuild_dap.toggle_breakpoint, { desc = "Toggle Breakpoint" })
  vim.keymap.set("n", "<leader>B", xcodebuild_dap.toggle_message_breakpoint, { desc = "Toggle Message Breakpoint" })
  vim.keymap.set("n", "<leader>dx", function()
    xcodebuild_dap.terminate_session()
    local on_terminated = dap.listeners.after["event_terminated"]["me"]
    if on_terminated then
      on_terminated()
    end
  end, { desc = "Terminate debugger" })
end

---@type Lang
return {
  plugins = {
    {
      "wojciech-kulik/xcodebuild.nvim",
      -- xcodebuild と xcrun が要るので macOS 以外では読み込まない
      cond = vim.fn.has("mac") == 1,
      ft = "swift",
      dependencies = {
        "folke/snacks.nvim",
        "MunifTanjim/nui.nvim",
        "nvim-treesitter/nvim-treesitter",
      },
      config = function()
        local progress_handle
        require("xcodebuild").setup({
          show_build_progress_bar = false,
          integrations = {
            oil_nvim = { enabled = true },
            pymobiledevice = { enabled = true },
          },
          logs = {
            auto_open_on_success_tests = false,
            auto_open_on_failed_tests = false,
            auto_open_on_success_build = false,
            auto_open_on_failed_build = false,
            auto_focus = false,
            auto_close_on_app_launch = true,
            only_summary = true,
            notify = function(message, severity)
              local fidget = require("fidget")
              if progress_handle then
                progress_handle.message = message
                if not message:find("Loading") then
                  progress_handle:finish()
                  progress_handle = nil
                  if vim.trim(message) ~= "" then
                    fidget.notify(message, severity)
                  end
                end
              else
                fidget.notify(message, severity)
              end
            end,
            notify_progress = function(message)
              local progress = require("fidget.progress")
              if progress_handle then
                progress_handle.title = ""
                progress_handle.message = message
              else
                progress_handle = progress.handle.create({
                  message = message,
                  lsp_client = { name = "xcodebuild.nvim" },
                })
              end
            end,
          },
          code_coverage = { enabled = true },
        })

        vim.keymap.set("n", "<leader>X", "<cmd>XcodebuildPicker<cr>", { desc = "Show Xcodebuild Actions" })
        vim.keymap.set(
          "n",
          "<leader>xf",
          "<cmd>XcodebuildProjectManager<cr>",
          { desc = "Show Project Manager Actions" }
        )
        vim.keymap.set("n", "<leader>xb", "<cmd>XcodebuildBuild<cr>", { desc = "Build Project" })
        vim.keymap.set("n", "<leader>xB", "<cmd>XcodebuildBuildForTesting<cr>", { desc = "Build For Testing" })
        vim.keymap.set("n", "<leader>xr", "<cmd>XcodebuildBuildRun<cr>", { desc = "Build & Run Project" })
        vim.keymap.set("n", "<leader>xt", "<cmd>XcodebuildTest<cr>", { desc = "Run Tests" })
        vim.keymap.set("v", "<leader>xt", "<cmd>XcodebuildTestSelected<cr>", { desc = "Run Selected Tests" })
        vim.keymap.set("n", "<leader>xT", "<cmd>XcodebuildTestClass<cr>", { desc = "Run This Test Class" })
        vim.keymap.set("n", "<leader>xl", "<cmd>XcodebuildToggleLogs<cr>", { desc = "Toggle Xcodebuild Logs" })
        vim.keymap.set("n", "<leader>xc", "<cmd>XcodebuildToggleCodeCoverage<cr>", { desc = "Toggle Code Coverage" })
        vim.keymap.set(
          "n",
          "<leader>xC",
          "<cmd>XcodebuildShowCodeCoverageReport<cr>",
          { desc = "Show Code Coverage Report" }
        )
        vim.keymap.set("n", "<leader>xe", "<cmd>XcodebuildTestExplorerToggle<cr>", { desc = "Toggle Test Explorer" })
        vim.keymap.set("n", "<leader>xs", "<cmd>XcodebuildFailingSnapshots<cr>", { desc = "Show Failing Snapshots" })
        vim.keymap.set("n", "<leader>xd", "<cmd>XcodebuildSelectDevice<cr>", { desc = "Select Device" })
        vim.keymap.set("n", "<leader>xp", "<cmd>XcodebuildSelectTestPlan<cr>", { desc = "Select Test Plan" })
        vim.keymap.set("n", "<leader>xq", function()
          Snacks.picker.qflist()
        end, { desc = "Show QuickFix List" })
        vim.keymap.set("n", "<leader>xx", "<cmd>XcodebuildQuickfixLine<cr>", { desc = "Quickfix Line" })
        vim.keymap.set("n", "<leader>xa", "<cmd>XcodebuildCodeActions<cr>", { desc = "Show Code Actions" })

        -- デバッガーを先に読み込んでいたときは、ここで Xcode 用のキーに差し替える
        if package.loaded["dap"] then
          setup_dap(require("dap"))
        end
      end,
    },
  },
  servers = {
    -- Swift のツールチェーンが無いマシン（Windows）では起動しない。C と C++ は clangd が受け持つ
    sourcekit = {
      ft = { "swift" },
      exe = "sourcekit-lsp",
      config = { root_markers = { "Package.swift", ".git" } },
    },
  },
  formatters = { swift = { "swiftformat" } },
  save = { swift = true },
  linters = { swift = { "swiftlint" } },
  dap = setup_dap,
}
