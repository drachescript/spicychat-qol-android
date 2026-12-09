"""Bounded read-only GitHub HTTP transport. No tokens in errors or redirects."""
import email.utils
import http.client
import os
import random
import socket
import time
import urllib.error
import urllib.parse
import urllib.request


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def delay_for(status, headers, message, attempt, now, jitter):
    if status in (429, 403):
        primary = headers.get("X-RateLimit-Remaining") == "0"
        secondary = "secondary rate limit" in message.lower() or "abuse detection" in message.lower()
        if status == 403 and not (primary or secondary):
            return None
        waits = [min(2 ** attempt, 30) + jitter]
        retry_after = headers.get("Retry-After")
        if retry_after:
            try:
                waits.append(max(0, float(retry_after)))
            except ValueError:
                try:
                    waits.append(max(0, email.utils.parsedate_to_datetime(retry_after).timestamp() - now))
                except (ValueError, TypeError, OverflowError):
                    return None
        if primary:
            try:
                waits.append(max(0, float(headers["X-RateLimit-Reset"]) - now) + 1)
            except (KeyError, ValueError, TypeError):
                return None
        elif not retry_after:
            waits.append(60)
        return max(waits)
    if status in (408, 500, 502, 503, 504, None):
        return min(2 ** attempt, 30) + jitter
    return None


def get(url, limit=20_000_000, *, attempts=4, budget=120, timeout=30,
        opener=None, sleep=time.sleep, monotonic=time.monotonic, wall=time.time,
        jitter=random.random):
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme != "https" or parsed.netloc not in ("api.github.com", "github.com"):
        raise ValueError("Unexpected GitHub request host")
    headers = {"User-Agent": "DragonScript-GitHub-Read/1", "Accept": "application/vnd.github+json",
               "X-GitHub-Api-Version": "2022-11-28"}
    if parsed.netloc == "api.github.com":
        token = os.environ.get("GH_TOKEN")
        if not token:
            raise ValueError("GH_TOKEN required for GitHub API metadata")
        headers["Authorization"] = "Bearer " + token
        client = opener or urllib.request.build_opener(NoRedirect())
    else:
        # Public release asset downloads use no Authorization header.
        client = opener or urllib.request.build_opener()
    start = monotonic()
    for attempt in range(attempts):
        left = budget - (monotonic() - start)
        if left <= 0:
            raise RuntimeError("GitHub read retry budget exhausted")
        status = None
        response_headers = {}
        message = ""
        try:
            req = urllib.request.Request(url, headers=headers)
            with client.open(req, timeout=min(timeout, left)) as response:
                data = response.read(limit + 1)
            if len(data) > limit:
                raise ValueError("GitHub response exceeds size limit")
            return data
        except urllib.error.HTTPError as exc:
            status = exc.code
            response_headers = exc.headers
            message = exc.read(4096).decode("utf-8", "replace")
            exc.close()
        except (urllib.error.URLError, TimeoutError, ConnectionError, http.client.IncompleteRead) as exc:
            reason = getattr(exc, "reason", exc)
            # TLS certificate failures and permanent DNS name failures are not transient.
            import ssl
            if isinstance(reason, ssl.SSLCertVerificationError) or (
                isinstance(reason, socket.gaierror) and reason.errno == socket.EAI_NONAME
            ):
                raise RuntimeError("Permanent GitHub connection failure") from None
        wait = delay_for(status, response_headers, message, attempt, wall(), jitter())
        if wait is None:
            raise RuntimeError(f"Permanent GitHub read failure: HTTP {status}") from None
        if attempt + 1 >= attempts or wait >= budget - (monotonic() - start):
            raise RuntimeError(f"GitHub read retry budget exhausted (HTTP {status})") from None
        print(f"Transient GitHub read failure (HTTP {status}); retry in {wait:.1f}s", flush=True)
        sleep(wait)
    raise RuntimeError("GitHub read retry budget exhausted")
