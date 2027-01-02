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

  # T3 0.1.18 only loads "syntax" for imported themes. Published themes can
  # override the inline Pierre Dark / T3 Light colors inside chat fences.
  syntax =
    mode:
    let
      dark = mode == "dark";
      root = if dark then ":root.dark" else ":root:not(.dark)";
      block = "${root} .chat-markdown-codeblock pre";
      color = role: "{{colors.${role}.${mode}.hex}}";
      tokens =
        darkColors: lightColors: foreground:
        let
          sources = if dark then darkColors else lightColors;
          selectors = map (hex: "[style*='#${hex}' i]") sources;
        in
        "${block} code span:is(${builtins.concatStringsSep ", " selectors}) { color: ${foreground} !important; }";
      # Keep strings, types and literals distinct even on monochrome wallpapers.
      tint = night: day: "color-mix(in srgb, ${color "primary"} 24%, ${if dark then night else day})";
    in
    builtins.concatStringsSep "\n" [
      "${block} { color: ${color "on_surface"} !important; }"
      (tokens [ "ff678d" ] [ "b12251" ] (color "tertiary")) # keywords
      (tokens [ "9d6afb" ] [ "693acf" ] (color "primary")) # functions
      (tokens [ "d568ea" "60d199" "ff855e" ] [ "912ba7" "0e6944" "a43d23" ] (tint "#72dfef" "#006078")) # types
      (tokens [ "5ecc71" "61d5c0" "64d1db" ] [ "106a2b" "0b685b" "0d6971" ] (tint "#8ce68f" "#12651f")) # strings
      (tokens [ "68cdf2" "ffd452" "ffab16" ] [ "0b5267" "735b02" "7e540e" ] (tint "#ffd078" "#834600")) # literals
      (tokens [ "08c0ef" "69b1ff" "009fff" ] [ "006781" "0d4c7d" "00609f" ] (color "secondary")) # operators
      (tokens [ "ffa359" "a3a3a3" "fafafa" ] [ "8f4e17" "0a0a0a" ] (color "on_surface")) # identifiers
      (tokens [ "636363" ] [ "4b4b4b" ] (color "on_surface_variant")) # punctuation
      (tokens [ "737373" ] [ "5c5c5c" ]
        "color-mix(in srgb, ${color "on_surface_variant"} 80%, ${color "surface_container_low"})"
      ) # comments
    ];
in
{
  name = "Dux";
  appearance = "dark";
  colors = palette "dark";
  variants.light = palette "light";
  css = syntax "dark" + "\n" + syntax "light";
}
