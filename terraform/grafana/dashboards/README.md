# Grafana Dashboards

Managed by Terraform in [main.tf](../../stages/grafana/main.tf).

## Upstream Sources

- **`victoriametrics.json`** (`v1.156.0`, Grafana.com [10229][vm-gnet])
  - Upstream: [VictoriaMetrics/VictoriaMetrics][vm-upstream]
  - Adaptations: set title to `VictoriaMetrics`; drop `description`, upstream
    support links, datasource variable, and `__inputs`; pin datasource to
    `__DS_UID__` (injected by Terraform per folder); query `$job` via `vm_rows`
    (nixpkgs builds omit the `victoria-metrics-` prefix on
    `vm_app_version.version`).
- **`victorialogs.json`** (`v1.54.0`, Grafana.com [22084][vl-gnet])
  - Upstream: [VictoriaMetrics/VictoriaLogs][vl-upstream]
  - Adaptations: set title to `VictoriaLogs`; drop `description`, upstream
    support links, datasource variable, and `__inputs`; pin datasource to
    `__DS_UID__`; query `$job` via `vl_storage_rows`; replace `short_version`
    with `version`.
- **`vmauth.json`** (`v1.156.0`, Grafana.com [14191][vmauth-gnet])
  - Upstream: [VictoriaMetrics/VictoriaMetrics (vmauth)][vmauth-upstream]
  - Adaptations: set title to `vmauth`; drop `description`, upstream support
    links, datasource variable, and `__inputs`; pin datasource to `__DS_UID__`;
    query `$job` via `vmauth_config_last_reload_successful`.
- **`garage.json`** (`main-v2`, dashboard version `36`)
  - Upstream: [deuxfleurs/garage][garage-upstream]
  - Adaptations: pin datasource to `victoriametrics`; drop `description`,
    datasource variable, and upstream hardcoded `10.83.2.3:3903` exclusion
    override.
- **`synapse.json`** (`v1.165.0`)
  - Upstream: [element-hq/synapse][synapse-upstream]
  - Adaptations: drop `__inputs`, `description`, and datasource variable; pin
    datasource to `victoriametrics`.
- **`livekit.json`** (`v1.14.0`)
  - Upstream: [livekit/livekit][livekit-upstream]
  - Adaptations: set title to `LiveKit`; drop `__inputs`; pin panel
    datasource to `victoriametrics`.
- **`minecraft.json`** (Grafana.com [14755][mc-gnet])
  - Currently commented out in `main.tf`.
- **`system.json`**, **`http-response.json`**
  - Custom dashboards querying self-hosted `victoriametrics` (`instance` label
    and `blackbox_exporter` probes).
- **TODO: Matrix Authentication Service (MAS)**
  - Upstream does not yet provide an official Grafana dashboard (currently a
    draft in [matrix-authentication-service#4306][mas-dashboard-pr]). Add it
    once merged upstream.

[vm-upstream]: https://github.com/VictoriaMetrics/VictoriaMetrics/blob/master/dashboards/victoriametrics.json
[vm-gnet]: https://grafana.com/grafana/dashboards/10229
[vl-upstream]: https://github.com/VictoriaMetrics/VictoriaLogs/blob/master/dashboards/victorialogs.json
[vl-gnet]: https://grafana.com/grafana/dashboards/22084
[vmauth-upstream]: https://github.com/VictoriaMetrics/VictoriaMetrics/blob/master/dashboards/vmauth.json
[vmauth-gnet]: https://grafana.com/grafana/dashboards/14191
[garage-upstream]: https://git.deuxfleurs.fr/Deuxfleurs/garage/src/branch/main-v2/script/telemetry/grafana-garage-dashboard-prometheus.json
[synapse-upstream]: https://github.com/element-hq/synapse/blob/develop/contrib/grafana/synapse.json
[livekit-upstream]: https://github.com/livekit/livekit/blob/master/deploy/grafana/livekit-server-overview.json
[mas-dashboard-pr]: https://github.com/element-hq/matrix-authentication-service/pull/4306
[mc-gnet]: https://grafana.com/grafana/dashboards/14755

## Upgrading VictoriaMetrics / VictoriaLogs / vmauth Dashboards

Set `VM_VER` and `VL_VER` to the deployed versions and run from the repo root:

```bash
VM_VER="v1.156.0"
VL_VER="v1.54.0"
RAW="https://raw.githubusercontent.com/VictoriaMetrics"
DIR="terraform/grafana/dashboards"

curl -fsSL "$RAW/VictoriaMetrics/$VM_VER/dashboards/victoriametrics.json" \
  -o "$DIR/victoriametrics.json"
curl -fsSL "$RAW/VictoriaMetrics/$VM_VER/dashboards/vmauth.json" \
  -o "$DIR/vmauth.json"
curl -fsSL "$RAW/VictoriaLogs/$VL_VER/dashboards/victorialogs.json" \
  -o "$DIR/victorialogs.json"

declare -A TITLES=(
  [victoriametrics]="VictoriaMetrics"
  [victorialogs]="VictoriaLogs"
  [vmauth]="vmauth"
)

for f in victoriametrics victorialogs vmauth; do
  p="$DIR/$f.json"
  jq --arg title "${TITLES[$f]}" '
    .title = $title
    | del(.__inputs, .description)
    | .links |= map(select(.title | test("support"; "i") | not))
    | walk(
        if type == "string" and (
          . == "$ds" or . == "${ds}"
          or . == "$DS_PROMETHEUS" or . == "${DS_PROMETHEUS}"
        ) then "__DS_UID__" else . end
      )
    | .templating.list |= map(select(.type != "datasource"))
  ' "$p" > "$p.tmp" && mv "$p.tmp" "$p"
done

sed -i \
  's/vm_app_version{version=~\\"victoria-metrics-\.\*\\"}/vm_rows/g' \
  "$DIR/victoriametrics.json"
sed -i \
  's/vm_app_version{version=~\\"victoria-logs-\.\*\\"}/vl_storage_rows/g' \
  "$DIR/victorialogs.json"
sed -i 's/short_version/version/g' "$DIR/victorialogs.json"
VMAUTH_METRIC="vmauth_config_last_reload_successful"
sed -i \
  "s/vm_app_version{version=~\\\\\"\\^vmauth\\.\\*\\\\\"}/$VMAUTH_METRIC/g" \
  "$DIR/vmauth.json"

nix fmt
```

## Upgrading Garage Dashboard

```bash
GARAGE_URL="https://git.deuxfleurs.fr/Deuxfleurs/garage/raw/branch/main-v2"
GARAGE_PATH="script/telemetry/grafana-garage-dashboard-prometheus.json"
OUT="terraform/grafana/dashboards/garage.json"

curl -fsSL "$GARAGE_URL/$GARAGE_PATH" -o "$OUT"
jq '
  del(.description)
  | walk(if type == "string" and . == "${datasource}"
         then "victoriametrics" else . end)
  | .templating.list |= map(select(.type != "datasource"))
  | (.panels[] | select(.id == 6)).fieldConfig.overrides = []
' "$OUT" > "$OUT.tmp" && mv "$OUT.tmp" "$OUT"

nix fmt
```

## Upgrading Synapse Dashboard

Set `SYNAPSE_VER` to the deployed version and run from the repo root:

```bash
SYNAPSE_VER="v1.165.0"
SYNAPSE_URL="https://raw.githubusercontent.com/element-hq/synapse/$SYNAPSE_VER"
OUT="terraform/grafana/dashboards/synapse.json"

curl -fsSL "$SYNAPSE_URL/contrib/grafana/synapse.json" -o "$OUT"
jq '
  del(.__inputs, .description)
  | walk(if type == "string" and . == "${DS_PROMETHEUS}"
         then "victoriametrics" else . end)
  | .templating.list |= map(select(.type != "datasource"))
' "$OUT" > "$OUT.tmp" && mv "$OUT.tmp" "$OUT"

nix fmt
```

## Upgrading LiveKit Dashboard

Set `LIVEKIT_VER` to the deployed version and run from the repo root:

```bash
LIVEKIT_VER="v1.14.0"
LIVEKIT_URL="https://raw.githubusercontent.com/livekit/livekit/$LIVEKIT_VER"
OUT="terraform/grafana/dashboards/livekit.json"

curl -fsSL "$LIVEKIT_URL/deploy/grafana/livekit-server-overview.json" -o "$OUT"
jq '
  .title = "LiveKit"
  | del(.__inputs)
  | .panels |= map(.datasource = { type: "prometheus", uid: "victoriametrics" })
' "$OUT" > "$OUT.tmp" && mv "$OUT.tmp" "$OUT"

nix fmt
```
