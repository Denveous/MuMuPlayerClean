# Host hardening notes

`MuMuPlayerClean.ps1` operates on the Android guest over ADB. It does not change Windows firewall rules or the MuMu host binaries.

## Exposed host listeners

On the tested MuMu Player 12 build, `MuMuNxDevice.exe` listens on all interfaces:

- `0.0.0.0:24576` — gateway
- `0.0.0.0:23573` — frontend

The VM configuration maps these as `vm.nat.port_forward.gateway.host_port` and `vm.nat.port_forward.frontend.host_port`. An unauthenticated `GET http://127.0.0.1:24576/` returned `{"errcode":200,"message":"METHOD_NOT_ALLOWED"}`. Write endpoints were not enumerated.

ADB is different: the forwarded ADB ports (`16384`, `7555`, `5555`) were bound to `127.0.0.1` only.

The exposure depends on the Windows network profile. On the tested machine the Public and Private firewall profiles were disabled, so the gateway was reachable from the Ethernet address and from Tailscale addresses. This tool only reports the listeners; it does not enable or modify Windows Firewall.

## Restricting the gateway

Use one of these approaches if LAN or tailnet access to the emulator control gateway is not required.

### Windows Firewall

Run from an elevated PowerShell. This adds a block rule and enables the Public profile:

```powershell
New-NetFirewallRule -DisplayName 'Block MuMu gateway' -Direction Inbound -Protocol TCP -LocalPort 23573,24576 -Action Block -Profile Any
Set-NetFirewallProfile -Profile Public -Enabled True
```

Enabling a firewall profile affects every inbound service on that profile, not just MuMu. Review existing rules first. Leave the Private profile alone if Tailscale needs inbound access.

### MuMu-side bind

The tested 5.11 build does not expose a bind-address setting for the gateway or frontend. If a later build adds a loopback or bind-address option, prefer it over a firewall rule.

## Telemetry block

`-BlockTelemetry` adds a marked block to `%SystemRoot%\System32\drivers\etc\hosts` for these observed domains:

- `mumuglobal.com`
- `api.mumuglobal.com`
- `www.mumuglobal.com`
- `mumu-global.fp.ps.easebar.com`
- `g.fp.ps.netease.com`
- `a11.gdl.easebar.com`
- `event.sc.gearupportal.com`

The block is reversible with `-Restore` or by removing the `# MuMuPlayerClean telemetry block` section. Update and account endpoints under `mumuplayer.com` are intentionally not blocked.

## Scope

These notes describe observed behavior on one MuMu Player 12 installation. They are not a claim that the gateway is remotely exploitable. Treat any host service bound to `0.0.0.0` as reachable by every host that can route to the machine.
