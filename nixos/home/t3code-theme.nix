# T3 follows the selected appearance. Matugen supplies both palettes on every run.
let
  palette =
    mode:
    builtins.mapAttrs (_: role: "{{colors.${role}.${mode}.hex}}") {
      canvas = "surface";
      chrome = "surface_container_low";
      toolbar = "surface_container_low";
      toolbarForeground = "on_surface";
      toolbarBorder = "surface_container_high";
      toolbarControl = "surface_container";
      toolbarControlForeground = "on_surface";
      toolbarControlHover = "surface_container_highest";
      surface = "surface_container_low";
      surfaceRaised = "surface_container";
      surfaceOverlay = "surface_container_high";
      text = "on_surface";
      textMuted = "on_surface_variant";
      border = "surface_container_highest";
      input = "outline_variant";
      focus = "primary";
      accent = "primary";
      accentForeground = "on_primary";
      secondary = "surface_container_high";
      secondaryForeground = "on_surface";
      muted = "surface_container";
      mutedForeground = "on_surface_variant";
      placeholder = "on_surface_variant";
      secondaryLabel = "on_surface_variant";
      iconMuted = "on_surface_variant";
      error = "error";
      update = "primary";
      updateForeground = "on_secondary_container";
      updateSurface = "secondary_container";
      accentSurface = "secondary_container";
      accentSurfaceForeground = "on_secondary_container";
      messageSurface = "surface_container_high";
      messageForeground = "on_surface";
      messageAction = "primary";
      messageActionForeground = "on_primary";
      messageActionHover = "secondary";
      codeBackground = "surface_container_low";
      codeForeground = "on_surface";
      sidebar = "surface_container_low";
      sidebarForeground = "on_surface";
      sidebarMutedForeground = "on_surface_variant";
      sidebarControlSurface = "surface_container";
      sidebarRowHover = "surface_container_high";
      sidebarRowActive = "surface_container_highest";
      sidebarRowSelected = "secondary_container";
      sidebarBorder = "surface_container_high";
      terminalBackground = "surface";
      terminalForeground = "on_surface";
      terminalCursor = "primary";
      terminalSelection = "secondary_container";
      terminalScrollbar = "outline_variant";
      terminalScrollbarHover = "outline";
    };
in
{
  name = "Dux";
  appearance = "dark";
  colors = palette "dark";
  variants.light = palette "light";
}
