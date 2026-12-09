# Module: policy-zones

Guest / IoT isolation without full VRF: nft forward rules per zone interface.

```yaml
policy_zones:
  - name: guest
    interface: eth1.20   # or br-guest
    isolate: true        # block ↔ main LAN
    allow_wan: true
    allow_lan: false
```

Requires baseline chain `ubrouter_zones_fwd` (nat-firewall) + jump from `forward`.
