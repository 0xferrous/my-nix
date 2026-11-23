return {
  {
    "Julian/lean.nvim",
    ft = "lean",
    opts = {
      mappings = true,
      infoview = {
        autoopen = true,
        orientation = "auto",
      },
      graphics = {
        enabled = true,
      },
    },
    config = function(spec)
      require("lean").setup(spec.opts)
      vim.diagnostic.config({ update_in_insert = true })
    end,
  },
}
