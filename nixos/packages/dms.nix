{
  lib,
  dms,
  patchScreenIdle ? false,
}:
dms.overrideAttrs (old: {
  # kdl-go otherwise writes properties in random Go map order.
  patches = (old.patches or [ ]) ++ [ ../patches/dms/stable-keybinds.patch ];
  postInstall =
    (old.postInstall or "")
    + ''
      bar="$out/share/quickshell/dms/Modules/DBar"
      chmod u+w "$bar" "$bar/BarSection.qml" "$bar/Widgets" "$bar/Widgets/WorkspaceSwitcher.qml"
      patch -d "$out/share/quickshell/dms" -p1 < ${../patches/dms/workspace-spacing.patch}
    ''
    + lib.optionalString patchScreenIdle ''
      chmod u+w "$out/share/quickshell/dms/Services" "$out/share/quickshell/dms/Services/IdleService.qml"
      patch -d "$out/share/quickshell/dms" -p1 < ${../patches/dms/screen-idle.patch}
    '';
})
