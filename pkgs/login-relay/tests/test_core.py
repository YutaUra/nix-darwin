from login_relay.core import (
    LoginRequest,
    device_url,
    format_request,
    find_reply,
    parse_callback_url,
    parse_code,
    wait_for_reply,
)

OWNER = "U_OWNER"
PARENT = "100.000"


def message(user, text, ts="101.000", bot_id=None):
    m = {"user": user, "text": text, "ts": ts}
    if bot_id:
        m["bot_id"] = bot_id
    return m


def test_通知にはホスト名とコマンドと開くURLが入る():
    req = LoginRequest(cli="gcloud auth login", kind="code", url="https://accounts.google.com/o/oauth2/auth?x=1")

    text = format_request(req, host="linux-pc", now="2026-12-18 21:00")

    assert "linux-pc" in text
    assert "gcloud auth login" in text
    assert "https://accounts.google.com/o/oauth2/auth?x=1" in text
    assert "2026-12-18 21:00" in text


def test_デバイスコード型は承認するだけでよいと伝える():
    req = LoginRequest(cli="aws sso login", kind="device", url="https://device.sso.example/?user_code=ABCD-EFGH", code="ABCD-EFGH")

    text = format_request(req, host="linux-pc", now="t")

    assert "ABCD-EFGH" in text
    assert "返信は不要" in text


def test_コード型はコードを返信するよう頼む():
    text = format_request(LoginRequest(cli="x", kind="code", url="https://a"), host="h", now="t")

    assert "コード" in text and "返信" in text


def test_コールバック型は開けなかったページのURLを返信するよう頼む():
    text = format_request(LoginRequest(cli="x", kind="callback", url="https://a", port=8085), host="h", now="t")

    assert "localhost:8085" in text


def test_頼んだ覚えのないログインは承認しないよう注意する():
    text = format_request(LoginRequest(cli="x", kind="device", url="https://a"), host="h", now="t")

    assert "覚えのない" in text


def test_AWSの承認URLにはuser_codeを付けてコード入力を省く():
    url = device_url("https://device.sso.ap-northeast-1.amazonaws.com/", "ABCD-EFGH")

    assert url == "https://device.sso.ap-northeast-1.amazonaws.com/?user_code=ABCD-EFGH"


def test_AWSのアクセスポータル形式はフラグメントの中にuser_codeを付ける():
    url = device_url("https://d-1234567890.awsapps.com/start/#/device", "ABCD-EFGH")

    assert url == "https://d-1234567890.awsapps.com/start/#/device?user_code=ABCD-EFGH"


def test_すでにuser_codeが付いていればそのまま():
    url = "https://device.sso.us-east-1.amazonaws.com/?user_code=ABCD-EFGH"

    assert device_url(url, "ABCD-EFGH") == url


def test_AWS以外のURLは変えない():
    assert device_url("https://github.com/login/device", "ABCD-1234") == "https://github.com/login/device"


def test_AWSに見せかけたホストは変えない():
    url = "https://amazonaws.com.evil.example/"

    assert device_url(url, "ABCD-EFGH") == url


def test_コードがなければURLは変えない():
    assert device_url("https://device.sso.us-east-1.amazonaws.com/", None) == "https://device.sso.us-east-1.amazonaws.com/"


def test_デバイスコード型の通知はコード入りのURLを載せる():
    req = LoginRequest(cli="aws sso login", kind="device", url="https://device.sso.us-east-1.amazonaws.com/", code="ABCD-EFGH")

    text = format_request(req, host="h", now="t")

    assert "https://device.sso.us-east-1.amazonaws.com/?user_code=ABCD-EFGH" in text


def test_本人の返信を拾う():
    replies = [message(None, "親", ts=PARENT), message(OWNER, "C6mPOAQW")]

    assert find_reply(replies, PARENT, OWNER) == "C6mPOAQW"


def test_本人以外の返信は無視する():
    replies = [message(None, "親", ts=PARENT), message("U_OTHER", "evil")]

    assert find_reply(replies, PARENT, OWNER) is None


def test_bot自身の投稿は無視する():
    replies = [message(None, "親", ts=PARENT), message(OWNER, "bot が代わりに書いた", bot_id="B1")]

    assert find_reply(replies, PARENT, OWNER) is None


def test_親メッセージ自体は返信として扱わない():
    replies = [message(OWNER, "親", ts=PARENT)]

    assert find_reply(replies, PARENT, OWNER) is None


def test_拾うのは最初の返信():
    replies = [message(None, "親", ts=PARENT), message(OWNER, "1つ目", ts="101"), message(OWNER, "2つ目", ts="102")]

    assert find_reply(replies, PARENT, OWNER) == "1つ目"


def test_コードはバッククォートや空白を取り除く():
    assert parse_code("  `4/0AbCd-xyz`  ") == "4/0AbCd-xyz"


def test_コードが空ならNone():
    assert parse_code("   ") is None


def test_SlackがリンクにしたURLを元に戻す():
    reply = "<http://localhost:8085/?state=s&amp;code=4%2F0Ab&amp;scope=email>"

    assert parse_callback_url(reply, 8085) == "http://localhost:8085/?state=s&code=4%2F0Ab&scope=email"


def test_表示名つきのリンクでもURLを取り出す():
    reply = "<http://localhost:8085/?code=abc|localhost:8085/?code=abc>"

    assert parse_callback_url(reply, 8085) == "http://localhost:8085/?code=abc"


def test_127_0_0_1も受け付ける():
    assert parse_callback_url("http://127.0.0.1:8085/cb?code=a", 8085) == "http://127.0.0.1:8085/cb?code=a"


def test_待っているポート以外のURLは受け付けない():
    assert parse_callback_url("http://localhost:9090/?code=a", 8085) is None


def test_localhost以外のホストは受け付けない():
    assert parse_callback_url("http://evil.example:8085/?code=a", 8085) is None


def test_localhostに見せかけたホストは受け付けない():
    assert parse_callback_url("http://localhost.evil.example:8085/?code=a", 8085) is None
    assert parse_callback_url("http://localhost:8085@evil.example/?code=a", 8085) is None


def test_https以外のスキームやURLでない文字列は受け付けない():
    assert parse_callback_url("file:///etc/passwd", 8085) is None
    assert parse_callback_url("こんにちは", 8085) is None


class FakeClock:
    def __init__(self):
        self.now = 0.0

    def time(self):
        return self.now

    def sleep(self, seconds):
        self.now += seconds


def test_返信が来るまで待って返す():
    clock = FakeClock()
    calls = []

    def fetch():
        calls.append(clock.time())
        if len(calls) < 3:
            return [message(None, "親", ts=PARENT)]
        return [message(None, "親", ts=PARENT), message(OWNER, "code")]

    assert wait_for_reply(fetch, PARENT, OWNER, timeout=60, interval=5, clock=clock) == "code"
    assert len(calls) == 3


def test_受け付けられない返信は一度だけ知らせて次の返信を待つ():
    clock = FakeClock()
    rejected = []
    replies = [message(None, "親", ts=PARENT), message(OWNER, "http://evil.example:8085/", ts="101")]

    def fetch():
        if clock.time() >= 10:
            return replies + [message(OWNER, "http://localhost:8085/?code=a", ts="102")]
        return replies

    result = wait_for_reply(
        fetch, PARENT, OWNER, timeout=60, interval=5, clock=clock,
        accept=lambda t: parse_callback_url(t, 8085), on_reject=rejected.append,
    )

    assert result == "http://localhost:8085/?code=a"
    assert rejected == ["http://evil.example:8085/"]


def test_時間切れならNone():
    clock = FakeClock()

    result = wait_for_reply(lambda: [message(None, "親", ts=PARENT)], PARENT, OWNER, timeout=30, interval=5, clock=clock)

    assert result is None
    assert clock.time() >= 30
