import argparse
import os
import socket
import sys
from datetime import datetime
from pathlib import Path

from slack_sdk import WebClient

from .core import LoginRequest, format_request, parse_callback_url, parse_code, wait_for_reply

EXIT_TIMEOUT = 2


def _client() -> WebClient:
    token_file = Path(os.environ.get("LOGIN_RELAY_TOKEN_FILE", Path.home() / ".config/login-relay/bot-token"))
    return WebClient(token=token_file.read_text().strip())


def _env(name: str) -> str:
    value = os.environ.get(name)
    if not value:
        sys.exit(f"{name} が設定されていません")
    return value


def notify(args) -> int:
    req = LoginRequest(cli=args.cli, kind=args.kind, url=args.url, code=args.code, port=args.port)
    if req.kind == "callback" and not req.port:
        sys.exit("callback には --port が必要です")
    text = format_request(req, host=socket.gethostname(), now=datetime.now().strftime("%Y-%m-%d %H:%M"))
    res = _client().chat_postMessage(channel=_env("LOGIN_RELAY_CHANNEL"), text=text, unfurl_links=False)
    print(res["ts"])
    return 0


def wait(args) -> int:
    client = _client()
    channel = _env("LOGIN_RELAY_CHANNEL")
    if args.kind == "callback":
        accept = lambda text: parse_callback_url(text, args.port)
        hint = f"http://localhost:{args.port}/ で始まる URL を返信してください"
    else:
        accept = parse_code
        hint = "コードだけを返信してください"

    def fetch():
        return client.conversations_replies(channel=channel, ts=args.ts, limit=100)["messages"]

    def on_reject(_text):
        client.chat_postMessage(channel=channel, thread_ts=args.ts, text=f":x: 受け付けられませんでした。{hint}")

    value = wait_for_reply(
        fetch, args.ts, _env("LOGIN_RELAY_OWNER"), timeout=args.timeout, interval=args.interval,
        accept=accept, on_reject=on_reject,
    )
    if value is None:
        print("時間内に返信がありませんでした", file=sys.stderr)
        return EXIT_TIMEOUT
    print(value)
    return 0


def done(args) -> int:
    client = _client()
    channel = _env("LOGIN_RELAY_CHANNEL")
    ok = args.error is None
    text = ":white_check_mark: ログインできました" if ok else f":x: ログインできませんでした: {args.error}"
    client.chat_postMessage(channel=channel, thread_ts=args.ts, text=text)
    client.reactions_add(channel=channel, timestamp=args.ts, name="white_check_mark" if ok else "x")
    return 0


def main() -> None:
    parser = argparse.ArgumentParser(prog="login-relay", description="CLI のログイン待ちを Slack に知らせ、返信を受け取る")
    sub = parser.add_subparsers(required=True)

    p = sub.add_parser("notify", help="ログイン待ちを投稿し、投稿の ts を出力する")
    p.add_argument("--cli", required=True, help="実行したコマンド（例: gcloud auth login）")
    p.add_argument("--kind", required=True, choices=["device", "code", "callback"])
    p.add_argument("--url", required=True, help="開いて承認してもらう URL")
    p.add_argument("--code", help="device: ページに出るはずのコード")
    p.add_argument("--port", type=int, help="callback: CLI が待ち受けている localhost のポート")
    p.set_defaults(func=notify)

    p = sub.add_parser("wait", help="スレッドへの本人の返信を待ち、受け取った値を出力する")
    p.add_argument("ts")
    p.add_argument("--kind", required=True, choices=["code", "callback"])
    p.add_argument("--port", type=int)
    p.add_argument("--timeout", type=float, default=600)
    p.add_argument("--interval", type=float, default=5)
    p.set_defaults(func=wait)

    p = sub.add_parser("done", help="結果をスレッドに返す")
    p.add_argument("ts")
    p.add_argument("--error", help="失敗したときの理由")
    p.set_defaults(func=done)

    args = parser.parse_args()
    sys.exit(args.func(args))
