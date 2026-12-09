import io
import os
import unittest
from unittest.mock import patch
from urllib.error import HTTPError, URLError
from github_read import get, delay_for

class ReadTests(unittest.TestCase):
    def test_status_classification(self):
        self.assertIsNone(delay_for(401, {}, "", 0, 100, 0))
        self.assertIsNone(delay_for(403, {}, "Forbidden", 0, 100, 0))
        self.assertEqual(delay_for(403, {"X-RateLimit-Remaining":"0","X-RateLimit-Reset":"120"}, "", 0, 100, 0), 21)
        self.assertEqual(delay_for(429, {"Retry-After":"10"}, "", 0, 100, 0), 10)
        self.assertEqual(delay_for(403, {}, "secondary rate limit", 0, 100, 0), 60)
        self.assertEqual(delay_for(503, {}, "", 2, 100, 0), 4)
    def test_authenticated_retry(self):
        class Client:
            def __init__(self): self.calls=0
            def open(self, req, timeout):
                self.calls+=1
                assert req.get_header("Authorization") == "Bearer test-token"
                assert timeout <= 30
                if self.calls == 1: raise HTTPError(req.full_url,429,"limit",{"Retry-After":"2"},io.BytesIO(b""))
                if self.calls == 2: raise URLError(TimeoutError())
                return io.BytesIO(b'{"ok":true}')
        c=Client()
        waits=[]
        with patch.dict(os.environ, {"GH_TOKEN":"test-token"}):
            self.assertEqual(get("https://api.github.com/repos/a/b",opener=c,sleep=waits.append,jitter=lambda:0),b'{"ok":true}')
        self.assertEqual(c.calls,3)
        self.assertEqual(waits,[2,2])
    def test_permanent_and_exhaustion(self):
        class Client:
            def __init__(self,code): self.code=code;self.calls=0
            def open(self,req,timeout):
                self.calls+=1
                raise HTTPError(req.full_url,self.code,"error",{},io.BytesIO(b""))
        with patch.dict(os.environ, {"GH_TOKEN":"test-token"}):
            for code,count in [(401,1),(403,1),(503,3)]:
                c=Client(code)
                with self.assertRaises(RuntimeError): get("https://api.github.com/repos/a/b",opener=c,attempts=3,sleep=lambda _:None)
                self.assertEqual(c.calls,count)
    def test_public_download_has_no_token(self):
        class Client:
            def open(self,req,timeout):
                assert req.get_header("Authorization") is None
                return io.BytesIO(b"asset")
        with patch.dict(os.environ, {"GH_TOKEN":"test-token"}):
            self.assertEqual(get("https://github.com/a/b/releases/download/v1/a.zip",opener=Client()),b"asset")
    def test_reset_exceeds_budget(self):
        class Client:
            def open(self,req,timeout):
                raise HTTPError(req.full_url,403,"limit",{"X-RateLimit-Remaining":"0","X-RateLimit-Reset":"1000"},io.BytesIO(b""))
        with patch.dict(os.environ, {"GH_TOKEN":"test-token"}):
            with self.assertRaisesRegex(RuntimeError,"budget"):
                get("https://api.github.com/repos/a/b",opener=Client(),wall=lambda:100,budget=120,sleep=lambda _:self.fail("must not wait"))
