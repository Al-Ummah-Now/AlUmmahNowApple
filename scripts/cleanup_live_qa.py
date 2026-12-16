"""Remove this run's upload and stale native test uploads on the seeded creator's QA channels."""

from datetime import datetime, timedelta, timezone
import os
import re
import sys
from urllib.parse import quote, urlsplit

WEB = "https://videos.qa.alummahnow.net"
AUTH = "https://auth.qa.alummahnow.net"
API = "https://videos.api.qa.alummahnow.net"
EMAIL = "qa-creator@delivered.resend.dev"
PREFIX = "E2E Native "
MAX_VIDEOS = 50  # The Studio bulk endpoints' request limit.
MAX_PAGES = 10


def eligible(row, timestamp, batch, cutoff):
    title = row.get("title")
    if not isinstance(title, str) or not title.startswith(PREFIX):
        return False
    if title.startswith(f"{PREFIX}{batch} upload "):
        return True
    try:
        date = datetime.fromisoformat(row[timestamp].replace("Z", "+00:00"))
        return date < cutoff
    except (KeyError, AttributeError, TypeError, ValueError):
        return False


def collect(request, channel, deleted, batch, cutoff, limit):
    path = f"/api/channels/{quote(channel, safe='')}/content"
    params = {"limit": 100}
    if deleted:
        path += "/deleted"
    else:
        params.update(status="all", q=PREFIX.strip(), sort="newest")
    ids = []
    for _ in range(MAX_PAGES):
        page = request(path, channel, params=params)["result"]
        for row in page["items"]:
            if deleted and row["status"] != "deleted":
                continue
            if eligible(row, "deletedAt" if deleted else "dateCreated", batch, cutoff) and row["id"] not in ids:
                ids.append(row["id"])
                if len(ids) == limit:
                    return ids
        if not page.get("cursor"):
            break
        params["cursor"] = page["cursor"]
    return ids


def sweep(request, batch, now):
    if not re.fullmatch(r"[0-9]+-[0-9]+", batch):
        raise ValueError("Invalid workflow batch")
    remaining = MAX_VIDEOS
    cutoff = now - timedelta(hours=2)
    for channel in request("/api/channels/access")["data"]:
        if channel["role"] != "owner":
            continue
        channel_id = channel["id"]
        live = collect(request, channel_id, False, batch, cutoff, remaining)
        # Collect before mutating so offset pagination cannot skip or select a different row.
        trash = collect(request, channel_id, True, batch, cutoff, remaining - len(live)) if len(live) < remaining else []
        for action, ids in [("delete", live), ("purge", live + trash)]:
            if ids:
                result = request(f"/api/videos/bulk-{action}", channel_id, data={"videoIds": ids})
                if result["summary"]["succeeded"] != len(ids) or result["summary"]["failed"] != 0:
                    raise RuntimeError(f"Partial bulk {action}")
        remaining -= len(live) + len(trash)
        if remaining == 0:
            break
    return MAX_VIDEOS - remaining


def main():
    from playwright.sync_api import sync_playwright

    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(channel="chrome")
        try:
            page = browser.new_page()
            page.goto(WEB + "/api/auth/login?locale=en", wait_until="domcontentloaded")
            page.wait_for_url(AUTH + "/**")
            email = page.locator('input[name=email]')
            email.fill(EMAIL)
            password = page.locator('input[name=password]')
            if not password.is_visible():
                email.press("Enter")
            password.wait_for()
            if urlsplit(page.url).netloc != urlsplit(AUTH).netloc or urlsplit(page.url).scheme != "https":
                raise ValueError("Unexpected login origin")
            password.fill(os.environ["AUN_QA_PASSWORD"])
            password.press("Enter")
            page.wait_for_url(WEB + "/**")
            token = page.evaluate("""async () => (await (await fetch('/api/auth/token')).json()).accessToken""")
            if not token:
                raise ValueError("No QA creator session")

            def request(path, channel=None, **kwargs):
                headers = {"Authorization": f"Bearer {token}"}
                if channel:
                    headers["channelId"] = channel
                response = page.request.fetch(API + path, headers=headers, method="POST" if "data" in kwargs else "GET",
                                              max_redirects=0, timeout=15000, **kwargs)
                if not response.ok:
                    raise RuntimeError(f"QA API returned {response.status}")
                return response.json()

            count = sweep(request, os.environ["AUN_QA_UPLOAD_BATCH"], datetime.now(timezone.utc))
            print(f"Queued {count} native QA uploads for permanent deletion.")
        finally:
            browser.close()


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        # Browser exceptions can include form inputs or request headers.
        sys.exit(f"Native upload cleanup failed ({type(error).__name__}).")
