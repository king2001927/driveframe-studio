#!/usr/bin/env python3
"""本地联调服务：静态文件 + 车况接口。仅用于验证令牌登录链路。

有效令牌： demo-token-valid-0001   （或任意 demo-valid-*）
失效令牌： demo-token-expired     -> 14101
其他任意：                        -> 14102
用法： python3 mock/server.py [port]
"""
import json
import os
import sys
from datetime import datetime, timezone
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VALID_TOKEN = "demo-token-valid-0001"
EXPIRED_TOKEN = "demo-token-expired"


def bearer(header: str | None) -> str:
    if not header:
        return ""
    parts = header.split(None, 1)
    if len(parts) == 2 and parts[0].lower() == "bearer":
        return parts[1].strip()
    return ""


class Handler(SimpleHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(ROOT), **kwargs)

    def end_headers(self):
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "Authorization, Content-Type")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

    def log_message(self, fmt, *args):
        sys.stderr.write("[mock] %s - %s\n" % (self.address_string(), fmt % args))

    def send_json(self, status: int, payload: dict):
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_OPTIONS(self):
        self.send_response(204)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self):
        if self.path.split("?")[0] == "/api/v1/vehicle/status":
            self.handle_status()
            return
        super().do_GET()

    def do_POST(self):
        path = self.path.split("?")[0]
        if path == "/api/v1/auth/sms/send":
            self.handle_send_code()
        elif path == "/api/v1/auth/sms/verify":
            self.handle_verify()
        else:
            self.send_json(404, {"code": 404, "message": "接口不存在"})

    def handle_status(self):
        token = bearer(self.headers.get("Authorization"))
        if not token:
            self.send_json(401, {"code": 14102, "message": "缺少令牌"})
            return
        if token == EXPIRED_TOKEN:
            self.send_json(401, {"code": 14101, "message": "token 已失效，请重新登录"})
            return
        if token == VALID_TOKEN or token.startswith("demo-valid-"):
            self.send_json(200, {
                "code": 0,
                "data": {
                    "vehicle": {"name": "暮影 MG7", "plate": "沪·DF 0526"},
                    "fuel": 63,
                    "range": 426,
                    "consumption": 9.6,
                    "coolant": 88,
                    "oil": 72,
                    "tank": 65,
                    "locked": True,
                    "cabin": 21.5,
                    "tyres": [2.3, 2.4, 2.3, 2.4],
                    "mileage": 16318,
                    "syncedAt": datetime.now(timezone.utc).isoformat(timespec="seconds"),
                },
            })
            return
        self.send_json(401, {"code": 14102, "message": "令牌无效或账号无该车权限"})

    def handle_send_code(self):
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length) if length else b"{}"
        try:
            payload = json.loads(raw or b"{}")
        except json.JSONDecodeError:
            payload = {}
        phone = str(payload.get("phone") or "")
        if not (len(phone) == 11 and phone.isdigit()):
            self.send_json(400, {"code": 10001, "message": "手机号格式不正确"})
            return
        self.send_json(200, {"code": 0, "data": {"sid": "mock-sid-0001", "expiresIn": 60}})

    def handle_verify(self):
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length) if length else b"{}"
        try:
            payload = json.loads(raw or b"{}")
        except json.JSONDecodeError:
            payload = {}
        if str(payload.get("vcode") or "") != "123456":
            self.send_json(401, {"code": 10500, "message": "验证码错误"})
            return
        self.send_json(200, {"code": 0, "data": {"token": VALID_TOKEN, "expiresAt": None}})


def main():
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8799
    server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    print(f"mock ready: http://127.0.0.1:{port}/  (root={ROOT})", flush=True)
    print(f"valid token: {VALID_TOKEN} | expired: {EXPIRED_TOKEN}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()