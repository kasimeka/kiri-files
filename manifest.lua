return {
  id = "files",
  name = "Files",
  version = "2.8.0",
  repo = "kasimeka/kiri-files",
  description = "Browse and manage your files, Android/data and Android/obb included",
  translations = {
    ["zh-Hans"] = {
      name = "文件",
      description = "浏览和管理你的文件，包括 Android/data 和 Android/obb",
    },
  },
  icon = "outlined.folder_open",
  api = 6,
  min_sdk = 24,
  entry = "init.lua",
  app = {
    name = "Files",
    icon = "filled.folder",
    launcher = true,
    opens = {
      { label = "Save as", actions = { "share", "view" }, mime_types = { "*/*" } },
    },
  },
  capabilities = {
    "app",
    "files.profiles",
    "files.read",
    "files.root",
    "files.write",
    "prefs",
  },
  hooks = {
    is_supported = false,
    is_active = false,
  },
}
