---
name: linux-pc-monitoring
description: 自宅の Linux PC（linux-pc、NixOS）の CPU 温度・負荷・メモリ・ディスク・ネットワークなどの状態と推移を、PC 上の Prometheus に PromQL で問い合わせて答える。Use when「linux-pc の状態を見て」「PC の温度は？」「さっき重かった？」「ディスクの空きは？」のように linux-pc の現在値や過去の推移を聞かれたとき、またはベンチマークや負荷テストの最中・前後の値を確かめるとき。Mac 自身の状態や、linux-pc の設定変更（NixOS の設定は nix-darwin リポジトリの hosts/linux-pc/）には使わない。
---

# linux-pc のモニタリング

linux-pc では node_exporter → Prometheus（15 秒ごと、30 日保存）→ Grafana が動いている。
どれも Tailscale 経由でだけ届く（宅内 LAN には開いていない）。

| 用途 | URL |
| --- | --- |
| Prometheus の HTTP API | `http://linux-pc:9090/api/v1/` |
| Grafana（人が見る画面） | `https://linux-pc.tailac853a.ts.net`（Tailscale のアカウントで自動ログイン。ダッシュボード「Node Exporter Full」） |

## 問い合わせ方

現在値:

```sh
curl -s http://linux-pc:9090/api/v1/query --data-urlencode 'query=<PromQL>' | jq '.data.result[] | {metric, value: .value[1]}'
```

推移（例: 直近 1 時間を 1 分刻み）:

```sh
curl -s http://linux-pc:9090/api/v1/query_range \
  --data-urlencode 'query=<PromQL>' \
  --data-urlencode "start=$(date -v-1H +%s)" --data-urlencode "end=$(date +%s)" --data-urlencode 'step=60'
```

期間の最大・平均だけ欲しいときは、query_range ではなく `max_over_time(<式>[1h:1m])` のようなサブクエリを query で投げる方が結果が小さい。

## よく使う PromQL

| 知りたいこと | PromQL |
| --- | --- |
| CPU 使用率（%） | `100 - avg(rate(node_cpu_seconds_total{mode="idle"}[5m])) * 100` |
| 負荷（1 / 5 / 15 分） | `node_load1` / `node_load5` / `node_load15` |
| CPU 温度の最大（°C） | `max(node_hwmon_temp_celsius{chip=~"platform_coretemp.*"})` |
| 直近 1 時間の CPU 温度の最大 | `max_over_time(max(node_hwmon_temp_celsius{chip=~"platform_coretemp.*"})[1h:1m])` |
| メモリ使用率（%） | `(1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes) * 100` |
| `/` の空き（GiB） | `node_filesystem_avail_bytes{mountpoint="/"} / 2^30` |
| NVMe の温度（°C） | `node_hwmon_temp_celsius{chip="nvme_nvme0",sensor="temp1"}` |
| 起動してからの時間（h） | `(time() - node_boot_time_seconds) / 3600` |
| Wi-Fi の受信 / 送信（Mbps） | `rate(node_network_receive_bytes_total{device="wlp131s0"}[5m]) * 8 / 1e6`（送信は `transmit`） |
| 収集できているか | `up{job="node"}`（1 なら正常） |
| Claude Code のセッション数（種類・プロジェクト別） | `sum by (kind, project) (claude_code_sessions)` |
| Claude Code のセッションが使っているメモリ（GiB） | `sum by (kind, project) (claude_code_memory_bytes) / 2^30` |
| remote-control が動いているか | `claude_code_remote_control_up`（1 なら動いている） |

Claude Code のセッションの `kind` は `interactive`（ターミナルで対話）/ `remote`（remote-control 経由。claude.ai/code やアプリから始めたもの）/ `print`（`claude -p`）。`project` は作業ディレクトリの名前で、ホームなら `~`。remote-control は personal（`~/work/github.com/YutaUra/personal`）で systemd のサービス `claude-remote-control-personal` として常駐している。

温度センサーの `chip` は `platform_coretemp_0`（CPU）、`nvme_nvme0`（SSD）、`i2c_0_0_0051` と `i2c_0_0_0053`（メモリ 2 枚）、`ieee80211_phy0`（Wi-Fi）。
一覧は `count by (chip) (node_hwmon_temp_celsius)` で出る。

## 目安

- Core Ultra 9 285K の温度の上限は 105°C。90°C を超え続けるなら冷却を疑う
- NVMe は 70°C を超えたらエアフローを見直す
- 2026-12-04 のアイドル時: CPU 34°C、NVMe 40°C、メモリ使用率 3%、load1 0.1

## つながらないとき

1. Mac の Tailscale がオンか（`tailscale status | grep linux-pc`）
2. PC 自体が落ちていないか（`tailscale ping linux-pc`）。Wi-Fi が切れていることがある
3. Prometheus だけ落ちているなら `ssh linux-pc systemctl status prometheus`

答えるときは、値に単位と取得時刻を添え、「いつと比べて」が要る質問には query_range か `*_over_time` で推移も見る。
