"""Run a command signed in to QA: `python3 scripts/qa_read_check.py <command...>` with QA_SEED_PASSWORD set.

The command gets an access token for each seeded account in its environment (AUN_QA_CREATOR_TOKEN, AUN_QA_VIEWER_TOKEN,
AUN_QA_ADMIN_TOKEN), signed in as the apps' own QA clients, and never the password. Its output is passed on line by line
with the secrets taken out. Only QA sites: the hosts come from the brand's QA environment.
"""
import base64
import hashlib
import http.cookiejar
import json
import os
import secrets
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ACCOUNTS = {
    # environment variable: (seeded account, app)
    "AUN_QA_CREATOR_TOKEN": ("qa-creator@delivered.resend.dev", "studio"),
    "AUN_QA_VIEWER_TOKEN": ("qa-viewer@delivered.resend.dev", "viewer"),
    "AUN_QA_ADMIN_TOKEN": ("qa-admin@delivered.resend.dev", "admin"),
}


def settings():
    """(the QA auth site, each app's public client on it, each app's callback)."""
    brands = json.loads((ROOT / "brands/brands.json").read_text(encoding="utf-8"))
    brand = brands["brands"][0]
    host = brand["environments"]["qa"]["hosts"]["auth"]
    if ".qa." not in host:
        raise RuntimeError("The QA environment does not name a QA site")
    clients = json.loads((ROOT / "brands/default/apple.json").read_text(encoding="utf-8"))["clients"]["qa"]
    schemes = {**brands["sharedApps"]["urlSchemes"], **brand["apps"]["urlSchemes"]}
    callbacks = {app: f"{scheme}://auth/callback" for app, scheme in schemes.items()}
    return f"https://{host}", clients, callbacks


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *_):
        return None


def sign_in(site, client, callback, email, password):
    """The access token, through the site's own pages. Errors never carry an address, a code or an answer's body."""
    browser = urllib.request.build_opener(
        NoRedirect, urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))

    def step(url, form=None):
        data = None if form is None else urllib.parse.urlencode(form).encode()
        try:
            with browser.open(urllib.request.Request(url, data, {"User-Agent": "qa-read-check"}), timeout=30) as answer:
                return answer.status, None
        except urllib.error.HTTPError as error:
            place = error.headers.get("Location")
            return error.code, urllib.parse.urljoin(url, place) if place else None

    def follow(url):
        status = 0
        for _ in range(10):
            if not url or url.startswith(callback):
                break
            if not url.startswith(site + "/"):
                raise RuntimeError("The QA sign-in led to another site")
            status, url = step(url)
        return status, url

    verifier = secrets.token_urlsafe(32)
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
    state = secrets.token_hex(16)
    follow(site + "/authorize?" + urllib.parse.urlencode({
        "client_id": client, "redirect_uri": callback, "response_type": "code", "state": state,
        "code_challenge": challenge, "code_challenge_method": "S256"}))
    status, place = step(site + "/password/authorize", {"email": email, "password": password})
    if place:
        status, place = follow(place)
    if not place or not place.startswith(callback):
        raise RuntimeError(f"The QA sign-in did not finish: HTTP {status}")
    answer = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(place).query))
    if answer.get("state") != state or "code" not in answer:
        raise RuntimeError("The QA sign-in was refused")
    form = urllib.parse.urlencode({
        "grant_type": "authorization_code", "code": answer["code"], "redirect_uri": callback, "client_id": client,
        "code_verifier": verifier}).encode()
    request = urllib.request.Request(site + "/token", form, {"User-Agent": "qa-read-check"})
    try:
        with urllib.request.urlopen(request, timeout=30) as token:
            return json.load(token)["access_token"]
    except urllib.error.HTTPError as error:
        raise RuntimeError(f"The QA token was refused: HTTP {error.code}") from None


def retrying(action, attempts=3):
    """Again from the start when the network failed; a refusal is not retried."""
    for attempt in range(1, attempts + 1):
        try:
            return action()
        except (urllib.error.URLError, TimeoutError, ConnectionError) as error:
            if attempt == attempts:
                raise RuntimeError(f"QA could not be reached ({type(error).__name__})") from None
            time.sleep(5 * attempt)


def without(text, hidden):
    for value in hidden:
        text = text.replace(value, "***")
    return text


def main(command):
    password = os.environ.get("QA_SEED_PASSWORD", "")
    if not password:
        print("::error::QA_SEED_PASSWORD is not set: the read check cannot sign in to QA")
        return 1
    site, clients, callbacks = settings()
    environment = {name: value for name, value in os.environ.items() if name != "QA_SEED_PASSWORD"}
    hidden = [password]
    for name, (email, app) in ACCOUNTS.items():
        try:
            token = retrying(lambda: sign_in(site, clients[app], callbacks[app], email, password))
        except RuntimeError as error:
            print(f"::error::{email.split('@')[0]}: {error}")
            return 1
        environment[name] = token
        hidden.append(token)
        print(f"Signed in to QA as {email.split('@')[0]} ({app})", flush=True)
    with subprocess.Popen(
            command, cwd=ROOT, env=environment, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
            encoding="utf-8", errors="replace") as process:
        for line in process.stdout:
            print(without(line, hidden), end="", flush=True)
    return process.returncode


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
