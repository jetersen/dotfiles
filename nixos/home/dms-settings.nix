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
      graph = true;
      on = true;
    }
    {
      device = "memory";
      vals = [ "used" ];
      graph = true;
      on = true;
    }
  ]
  ++ (
    if sysmonGpuPciId != null then
      [
        {
          device = "gpu:${sysmonGpuPciId}";
          vals = [ "usage" ];
          graph = true;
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
      island = true;
      islandSatellitesEnabled = true;
      islandOuterGap = 0;
      islandCompactThickness = 32;
      islandReserveThickness = 38;
      position = 0;
      screenPreferences = [ "all" ];
      showOnLastDisplay = true;
      # The local Dux patch exposes gaps around and within the workspace switcher.
      leftWidgetGap = 2;
      leftWidgets = [
        "launcherButton"
        {
          id = "workspaceSwitcher";
          enabled = true;
          workspaceIndicatorStyle = "dots";
          workspaceGap = 2;
          showWorkspaceApps = true;
          showOccupiedWorkspacesOnly = true;
        }
        "focusedWindow"
      ];
      centerWidgets = [ ];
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
              "privacyIndicator"
            ]
            ++ (if showBatteryWidget then [ "battery" ] else [ ])
            ++ [ "controlCenterButton" ]
          );
      spacing = 0;
      innerPadding = 0;
      bottomGap = 0;
      # Floating widget backgrounds inherit the compact island's opacity.
      followInterfaceStyle = false;
      transparency = 0.7;
      islandExpandedOpacity = 1;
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
  currentThemeCategory = "dynamic";
  currentThemeName = "dynamic";
  registryThemeVariants.catppuccin.dark = {
    flavor = "mocha";
    accent = "mauve";
  };
  matugenScheme = "scheme-vibrant";
  matugenSpec = "dms";
  matugenSurfaceTint = "high";
  matugenContrast = 0;
  radiusStrength = 0;
  monoFontFamily = "JetBrainsMono Nerd Font";
  motionDuration = -1;
  enableRippleEffects = false;
  windSpeedUnit = "kmh";
  clipboardClickToPaste = true;
  clipboardEnterToPaste = true;
  screenshotAnnotate = true;
  screenshotConfirmRegion = false;
  screenshotNotify = false;
  wellbeingEnabled = true;
  wellbeingBreaksEnabled = true;
  notificationRules =
    map
      (pattern: {
        field = "appName";
        matchType = "contains";
        inherit pattern;
        conditions = [ ];
        action = "mute";
        urgency = "default";
        bypassDnd = false;
      })
      [
        "slack"
        "discord"
      ];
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
