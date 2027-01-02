# TrueNAS UI certificate renewal

The [Rocket timer](../../modules/truenas.nix) runs twice daily. The user
service needs a working `homelab` context in the default kubeconfig,
an unlocked Proton Pass CLI session and the project dependencies installed
with `npm ci` in `~/git/iac`. It reads only the `truenas-tls` Secret in
`cert-manager`. TrueNAS credentials stay on Rocket. Varlock reads
`TRUENAS_HOST` from the schema and `TRUENAS_TOKEN` from Proton Pass.

The [sync script](truenas-certificate.mjs) requires trusted HTTPS on
`truenas.jetersen.dev` before connecting to the TrueNAS JSON-RPC API.
The replacement certificate must also cover `truenas.lan.jetersen.dev`.
If the served leaf matches, the script skips the API. Otherwise it imports
the new key pair under a name derived from the leaf fingerprint, switches
the UI certificate and waits for the UI to restart. It confirms the change
only after a new TLS connection serves the expected leaf and a new API
session reports the selected certificate ID. A failed verification leaves
TrueNAS to roll back after two minutes. Old certificate records are retained.

Check the user service on Rocket with these commands.

```sh
systemctl --user status truenas-certificate.timer
journalctl --user -u truenas-certificate.service -n 20
```

If the timer failed, check the kubeconfig, Proton Pass login and certificate
validity. Once fixed, run `systemctl --user start truenas-certificate.service`.
If the NAS certificate has already expired, restore trusted HTTPS through
the NAS console before retrying. The script has no TLS bypass.
