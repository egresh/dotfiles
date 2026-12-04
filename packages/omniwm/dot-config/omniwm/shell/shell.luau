return {
    profiles = {
        default = {
            hiddenBar = {
                enabled = true,
            },
            leading = {
                "apple-menu",
                "fullscreen",
                "app-menu",
                "omniwm",
                "layout",
                "workspaces",
                "scratchpads",
            },
            theme = "tinty",
            trailing = {
                "network",
                "cpu",
                "gpu",
                "sensors",
                "media",
                "notifications",
                "volume",
                "wifi",
                "battery-details",
                "control-center",
                "system-stats",
                "clock",
            },
            workspaceBar = {
                autoHide = false,
                backgroundOpacity = 1.0,
                deduplicateAppIcons = false,
                height = 48.0,
                position = "belowMenuBar",
                reserveLayoutSpace = false,
                transparentBackground = false,
                yOffset = 20.0,
            },
        },
    },
}
