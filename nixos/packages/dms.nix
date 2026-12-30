{
  lib,
  dms,
  patchScreenIdle ? false,
}:
dms.overrideAttrs (
  old:
  {
    # kdl-go otherwise writes properties in random Go map order.
    patches = (old.patches or [ ]) ++ [ ../patches/dms/stable-keybinds.patch ];
  }
  // lib.optionalAttrs patchScreenIdle {
    postInstall = (old.postInstall or "") + ''
      chmod u+w "$out/share/quickshell/dms/Services" "$out/share/quickshell/dms/Services/IdleService.qml"
      patch -d "$out/share/quickshell/dms" -p1 < ${../patches/dms/screen-idle.patch}
    '';
  }
)
