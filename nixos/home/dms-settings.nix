{
  enableFprint ? false,
  showBatteryWidget ? false,
  sysmonGpuPciId ? null,
}:
let
  sysmonMetrics = [
    {
      device = "cpu";
      vals = [ "usage" ];
      graph = false;
      on = true;
    }
    {
      device = "memory";
      vals = [ "used" ];
      graph = false;
      on = true;
    }
  ]
  ++ (
    if sysmonGpuPciId != null then
      [
        {
          device = "gpu:${sysmonGpuPciId}";
          vals = [ "usage" ];
          graph = false;
          on = true;
        }
      ]
    else
      [ ]
  );
in
{
  barConfigs = [
    {
      id = "default";
      name = "Main Bar";
      enabled = true;
      position = 0;
      screenPreferences = [ "all" ];
      showOnLastDisplay = true;
      leftWidgets = [
        "launcherButton"
        {
          id = "workspaceSwitcher";
          enabled = true;
          workspaceIndicatorStyle = "dots";
          showWorkspaceApps = true;
          showOccupiedWorkspacesOnly = true;
        }
        "focusedWindow"
      ];
      centerWidgets = [
        "music"
        "clock"
        "weather"
      ];
      rightWidgets = [
        {
          id = "sysmon";
          enabled = true;
          metrics = sysmonMetrics;
        }
      ]
      ++
        map
          (id: {
            inherit id;
            enabled = true;
          })
          (
            [
              "systemTray"
              "clipboard"
              "notificationButton"
              "privacyIndicator"
            ]
            ++ (if showBatteryWidget then [ "battery" ] else [ ])
            ++ [ "controlCenterButton" ]
          );
      spacing = 0;
      innerPadding = 0;
      bottomGap = 0;
      transparency = 1;
      widgetTransparency = 1;
      squareCorners = false;
      noBackground = false;
      gothCornersEnabled = false;
      borderEnabled = false;
      fontScale = 1;
      autoHide = false;
      popupGapsAuto = true;
      widgetPadding = 8;
    }
  ];
  barElevationEnabled = false;
  workspaceNameIcons = {
    chat = {
      type = "icon";
      value = "chat";
    };
    music = {
      type = "icon";
      value = "music_note";
    };
    browser = {
      type = "icon";
      value = "home";
    };
  };
  updaterCheckOnStart = false;
  updaterNotify = false;
  currentThemeCategory = "registry";
  currentThemeName = "custom";
  registryThemeVariants.catppuccin.dark = {
    flavor = "mocha";
    accent = "mauve";
  };
  matugenScheme = "scheme-fidelity";
  radiusStrength = 0;
  monoFontFamily = "JetBrainsMono Nerd Font";
  motionDuration = -1;
  enableRippleEffects = false;
  windSpeedUnit = "kmh";
  screenshotAnnotate = true;
  niriLayoutGapsOverride = 0;
  niriLayoutRadiusOverride = 0;
  niriLayoutBorderSize = 0;
  builtInPluginSettings.dms_settings_search.trigger = "?";
  soundNewNotification = false;
  iconThemeDark = "Papirus-Dark";
  iconThemeLight = "Papirus-Dark";
  iconThemePerMode = false;
  inherit enableFprint;
  acMonitorTimeout = 900;
  batteryMonitorTimeout = 900;
  lockBeforeSuspend = true;
  greeterEnableFprint = false;
  greeterPamExternallyManaged = true;
}
