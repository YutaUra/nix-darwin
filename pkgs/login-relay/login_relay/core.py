import html
import time
from dataclasses import dataclass
from typing import Callable, Iterable, Optional
from urllib.parse import parse_qs, quote, urlsplit

LOCAL_HOSTS = ("localhost", "127.0.0.1")
AWS_DEVICE_HOST_SUFFIXES = (".amazonaws.com", ".awsapps.com")


@dataclass(frozen=True)
class LoginRequest:
    cli: str
    # device: URL を開いて承認するだけ / code: 承認後に出るコードを貼り戻す /
    # callback: 承認後に localhost へ戻ってくる（開けなかったページの URL を貼り戻す）
    kind: str
    url: str
    code: Optional[str] = None
    port: Optional[int] = None


def device_url(url: str, code: Optional[str]) -> str:
    """AWS の承認ページはクエリ（アクセスポータル形式はフラグメント）の user_code でコードの入力を省ける。"""
    if not code:
        return url
    parts = urlsplit(url)
    host = parts.hostname or ""
    if parts.scheme != "https" or not host.endswith(AWS_DEVICE_HOST_SUFFIXES):
        return url
    if "user_code" in parse_qs(parts.query) or "user_code=" in parts.fragment:
        return url
    param = "user_code=" + quote(code, safe="-")
    if parts.fragment:
        sep = "&" if "?" in parts.fragment else "?"
        return url + sep + param
    sep = "&" if parts.query else "?"
    return url + sep + param


def format_request(req: LoginRequest, host: str, now: str) -> str:
    url = device_url(req.url, req.code) if req.kind == "device" else req.url
    lines = [
        f":closed_lock_with_key: *{host} でログインを待っています*",
        f"コマンド: `{req.cli}`",
        f"時刻: {now}",
        "",
        "1. 次の URL を開いて承認してください",
        url,
    ]
    if req.kind == "device":
        if req.code:
            lines.append(f"   ページに `{req.code}` と出ていることを確かめてから承認してください")
        lines.append("2. 承認すれば終わりです。返信は不要です")
    elif req.kind == "code":
        lines.append("2. 承認後に表示されるコードを、このスレッドに返信してください（Claude Code のチャットでも可）")
    elif req.kind == "callback":
        lines.append(
            f"2. 承認後、ページが開けずに止まります。アドレスバーの `http://localhost:{req.port}/…` の URL を、"
            "このスレッドに返信してください（Claude Code のチャットでも可）"
        )
    else:
        raise ValueError(f"unknown kind: {req.kind}")
    lines += ["", ":warning: 頼んだ覚えのないログインなら、承認しないでください"]
    return "\n".join(lines)


def owner_replies(messages: Iterable[dict], parent_ts: str, owner: str):
    for m in messages:
        # bot_id 付きは、本人のトークンを使ったアプリの投稿など、本人が手で書いたものではないため除く。
        if m.get("ts") == parent_ts or m.get("bot_id") or m.get("user") != owner:
            continue
        yield m


def find_reply(messages: Iterable[dict], parent_ts: str, owner: str) -> Optional[str]:
    for m in owner_replies(messages, parent_ts, owner):
        return m.get("text", "")
    return None


def _unslack(text: str) -> str:
    text = text.strip()
    # Slack は URL を <URL> や <URL|表示名> に包み、& < > を実体参照にして返す。
    if text.startswith("<") and text.endswith(">"):
        text = text[1:-1].split("|", 1)[0]
    return html.unescape(text)


def parse_code(text: str) -> Optional[str]:
    code = _unslack(text).strip().strip("`").strip()
    return code or None


def parse_callback_url(text: str, port: int) -> Optional[str]:
    url = _unslack(text)
    if not url or any(c.isspace() for c in url):
        return None
    try:
        parts = urlsplit(url)
        actual_port = parts.port
    except ValueError:
        return None
    # 返信は linux-pc 上で curl する値になる。別のホストや別のローカルサービスを叩かせないよう、
    # 待ち受けている CLI のポートの localhost だけを通す。
    if parts.scheme != "http" or parts.username or parts.password:
        return None
    if parts.hostname not in LOCAL_HOSTS or actual_port != port:
        return None
    return url


def wait_for_reply(
    fetch: Callable[[], list],
    parent_ts: str,
    owner: str,
    timeout: float,
    interval: float,
    clock=time,
    accept: Callable[[str], Optional[str]] = lambda text: text,
    on_reject: Callable[[str], None] = lambda text: None,
) -> Optional[str]:
    rejected = set()
    deadline = clock.time() + timeout
    while True:
        for m in owner_replies(fetch(), parent_ts, owner):
            if m["ts"] in rejected:
                continue
            value = accept(m.get("text", ""))
            if value is not None:
                return value
            rejected.add(m["ts"])
            on_reject(m.get("text", ""))
        if clock.time() >= deadline:
            return None
        clock.sleep(interval)
