# Validates the platform: section of kiosk.yaml on the Raspberry Pi. Run by kioskctl check after the core rules.
def err($m): "ERROR: \($m)";
def wrn($m): "WARN: \($m)";
def strlist($p): if . != null and (type != "array" or (map(type == "string") | all | not)) then err("\($p) must be a list of strings") else empty end;
(.platform | if type == "object" then (keys - ["config_txt","cmdline","force_outputs","power_alert"])[] | wrn("platform: unknown key '\(.)'") else empty end),
(.platform.config_txt | strlist("platform.config_txt")),
(.platform.cmdline | strlist("platform.cmdline")),
(.platform.force_outputs | strlist("platform.force_outputs")),
(.platform.force_outputs // [] | if type == "array" then .[] | select(type == "string" and (test("^[A-Za-z]+-[A-Z]?-?[0-9]+:[0-9]+x[0-9]+(@[0-9]+)?$") | not)) | err("platform.force_outputs: '\(.)' must be like HDMI-A-1:1920x1080@60") else empty end),
(.platform.power_alert | if . != null and type != "boolean" then err("platform.power_alert must be true or false") else empty end),
(.chrome.browser | if . == "chrome" then wrn("chrome.browser: Google Chrome does not exist for Linux on ARM, the Pi uses chromium") else empty end)
