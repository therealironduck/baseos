-- Generic farm: one redstone signal. Everything about it is a setting.
return require("lib.farm")({
  settings = {
    { id = "output", kind = "output", label = "Output" },
  },
})
