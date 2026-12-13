# -*- coding: utf-8 -*-
"""内部 LLM 代理：唯一持有 SDJZU_API_KEY 的进程。

web 容器只把请求发给这个代理，自己环境里没有 key。
因此即使 Jinja2 SSTI 读出 web 的 os.environ，也拿不到模型密钥。
"""

import hmac
import json
import os
import time
import urllib.error
import urllib.request

from flask import Flask, jsonify, request

BASE_URL = (os.environ.get("SDJZU_BASE_URL")
            or "https://api.siliconflow.cn/v1").rstrip("/")
MODEL = os.environ.get("SDJZU_MODEL") or "deepseek-ai/DeepSeek-V3.2"

# 单镜像模式下 key 放在只有 proxy 用户可读的文件里；
# docker-compose 模式直接用环境变量。
API_KEY_FILE = (os.environ.get("SDJZU_API_KEY_FILE", "").strip()
                or "/app/secrets/api_key")
API_KEY = os.environ.get("SDJZU_API_KEY", "").strip()
if not API_KEY and API_KEY_FILE:
    try:
        with open(API_KEY_FILE, "r", encoding="utf-8") as f:
            API_KEY = f.read().strip()
    except OSError:
        API_KEY = ""

PROXY_TOKEN = os.environ.get("LLM_PROXY_TOKEN", "").strip()

app = Flask(__name__)
app.json.ensure_ascii = False


def _authorized():
    if not PROXY_TOKEN:
        return True
    supplied = (request.headers.get("X-Proxy-Token") or "").strip()
    return bool(supplied) and hmac.compare_digest(supplied, PROXY_TOKEN)


@app.get("/health")
def health():
    return jsonify({
        "status": "ok" if API_KEY else "unconfigured",
        "model": MODEL,
    })


@app.post("/v1/chat/completions")
def chat_completions():
    if not _authorized():
        return jsonify({"error": "unauthorized"}), 401
    if not API_KEY:
        return jsonify({"error": "proxy api key not configured"}), 503

    body = request.get_json(silent=True) or {}
    messages = body.get("messages")
    if not isinstance(messages, list) or not messages:
        return jsonify({"error": "messages is required"}), 400

    payload = {
        "model": MODEL,
        "messages": messages,
        "temperature": 0.85,
        "stream": False,
    }

    req = urllib.request.Request(
        BASE_URL + "/chat/completions",
        data=json.dumps(payload, ensure_ascii=False).encode("utf-8"),
        headers={
            "Authorization": "Bearer " + API_KEY,
            "Content-Type": "application/json",
            "Accept": "application/json",
            "User-Agent": "Lover-Simulator-Proxy/1.0",
        },
        method="POST",
    )
    last_error = None
    for attempt in range(2):
        try:
            with urllib.request.urlopen(req, timeout=120) as resp:
                data = resp.read()
                return (data, resp.status,
                        {"Content-Type": resp.headers.get("Content-Type",
                                                           "application/json")})
        except urllib.error.HTTPError as exc:
            # 不把上游的 Authorization 回显给 web；只返回错误体。
            detail = exc.read().decode("utf-8", "replace")[:1000]
            if attempt == 0 and exc.code in (429, 500, 502, 503, 504):
                last_error = exc
                time.sleep(2)
                continue
            return jsonify({
                "error": "upstream http error",
                "upstream_status": exc.code,
                "detail": detail,
            }), 502
        except Exception as exc:  # noqa: BLE001
            last_error = exc
            if attempt == 0:
                time.sleep(1)
                continue
            return jsonify({"error": "upstream request failed",
                            "detail": str(exc)[:300]}), 502

    return jsonify({"error": "upstream request failed",
                    "detail": str(last_error)[:300]}), 502


if __name__ == "__main__":
    port = int(os.environ.get("PORT", "8081"))
    app.run(host="0.0.0.0", port=port, debug=False, threaded=True)
