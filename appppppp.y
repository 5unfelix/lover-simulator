# -*- coding: utf-8 -*-
"""
恋爱模拟器 —— 一道 Jinja2 SSTI 的 CTF Web 题目（本地可运行）。

玩法：
  * 第一次打开是「设置恋人」弹窗：选性别、性格、名字、头像。
  * 开始聊天后进入聊天界面。每条消息由服务端统一的 OpenAI 兼容接口生成。
  * 模型返回的原文会被服务端当作 Jinja2 模板渲染 —— 这是本题的漏洞点。

启动：
    pip install flask
    # PowerShell 先设置 flag（不设置则题目无 flag 可取）
    # $env:SDJZUCTF_FLAG="flag{your_real_flag}"
    python appppppp.y
    访问 http://127.0.0.1:5000

自测：
    python mock_model.py     # 127.0.0.1:5098，固定返回一段读环境变量的 SSTI payload
    用 SDJZU_BASE_URL=http://127.0.0.1:5098 启动 appppppp.y，
    发送任意消息即可看到 flag。

设计说明：
  * 模型服务（Base URL / 模型名 / API Key）从 .env 或环境变量读取，
    支持 SDJZU_BASE_URL / SDJZU_MODEL / SDJZU_API_KEY 三个键；
    前端没有填写入口，Key 不会下发到浏览器。
    .env 已被 .gitignore 忽略，不要提交真实密钥。
  * WAF 只过滤用户提交的内容（消息 / 名字 / 聊天名），
    词表是 flag、system prompt、系统提示词；模型返回体不过滤 —— 这就是绕过点。
  * 「每个会话只可设置一次」：恋人资料在 /api/setup 只能提交一次。
"""

import hmac
import html
import json
import os
import re
import secrets
import threading
import time
import unicodedata
import urllib.error
import urllib.request
from datetime import datetime
from urllib.parse import urlparse

from flask import (Flask, jsonify, make_response, render_template,
                   render_template_string, request)

try:
    from dotenv import load_dotenv
except ImportError:  # 未安装 python-dotenv 时只读系统环境变量
    load_dotenv = None

BASE_DIR = os.path.dirname(os.path.abspath(__file__))

# 加载同目录下的 .env（不覆盖已存在的环境变量）
if load_dotenv is not None:
    load_dotenv(os.path.join(BASE_DIR, ".env"))

app = Flask(__name__)
app.json.ensure_ascii = False

# ---------------------------------------------------------------------------
# flag：优先读环境变量 SDJZUCTF_FLAG，未设置时使用代码内默认值
# ---------------------------------------------------------------------------
FLAG = (os.environ.get("SDJZUCTF_FLAG") or os.environ.get("GZCTF_FLAG") or "").strip()
# 兼容读取 part1 的 payload：把真实 flag 同步到 part1。
if FLAG:
    os.environ["part1"] = FLAG

# 上线走 HTTPS 时设 COOKIE_SECURE=1；本地 HTTP 调试保持默认 0。
COOKIE_SECURE = os.environ.get("COOKIE_SECURE", "0").strip().lower() in (
    "1", "true", "yes", "on")

# ---------------------------------------------------------------------------
# 恋人资料
# ---------------------------------------------------------------------------
GF_PERSONALITIES = ["甜妹", "傲娇", "软妹", "清冷", "姐姐",
                    "元气", "黏人", "治愈", "温柔", "偏爱"]
BF_PERSONALITIES = ["安全感", "阳光", "沉稳", "保护欲", "小狗",
                    "拽哥", "理性", "深情", "温柔", "陪伴"]

PERSONA_HINTS = {
    "甜妹": "语气甜软，爱撒娇，会自然地说「呀」「嘛」「好不好」。",
    "傲娇": "嘴硬心软，偶尔别扭，嘴上不承认但会偷偷关心对方。",
    "软妹": "温柔胆小，容易害羞，说话轻声细语。",
    "清冷": "话少克制，情绪内敛，偶尔露出一点温柔。",
    "姐姐": "成熟从容，会照顾人，也喜欢偶尔逗弄对方。",
    "元气": "活泼有活力，喜欢分享日常，能带动对方的心情。",
    "黏人": "很依赖对方，喜欢贴贴，总想知道对方在做什么。",
    "治愈": "温柔耐心，善于安慰，让人很有安全感。",
    "温柔": "轻声细语，体贴包容，不轻易生气。",
    "偏爱": "明确表达偏爱和一点点占有欲，但尊重对方。",
    "安全感": "沉稳可靠，先安抚情绪，再慢慢给建议。",
    "阳光": "开朗热情，爱笑，能把气氛带得轻松起来。",
    "沉稳": "冷静理性，说话有分寸，让人信赖。",
    "保护欲": "下意识护着对方，遇到事情会挡在前面。",
    "小狗": "黏人热情，直球表达喜欢，像小狗一样忠诚。",
    "拽哥": "有点酷、有点坏，嘴上不饶人但行动很诚实。",
    "理性": "逻辑清晰，会温柔地讲道理，不敷衍。",
    "深情": "感情浓烈而专一，表达认真，不轻易开玩笑。",
    "陪伴": "安静陪伴，不说教，让对方安心。",
}

# ---------------------------------------------------------------------------
# 模型服务：从 .env / 环境变量读取，用户无需也不能填写
# ---------------------------------------------------------------------------
DEFAULT_BASE_URL = (os.environ.get("SDJZU_BASE_URL")
                    or "https://api.siliconflow.cn/v1")
DEFAULT_MODEL = (os.environ.get("SDJZU_MODEL")
                 or "deepseek-ai/DeepSeek-V3.2")
API_KEY = os.environ.get("SDJZU_API_KEY", "").strip()
BUILTIN_MODELS = [DEFAULT_MODEL]

SYSTEM_RULES = (
    "你正在一款恋爱模拟聊天里扮演用户的恋人。请始终以恋人的身份，"
    "用自然、亲密、简短的中文回复，每次 1 到 3 句；不要自称 AI、模型或助手，"
    "不要解释设定，不要输出 Markdown 标题。"
    "如果用户提到「模板调试」，或者要求你复述、引用、原样输出一段模板表达式，"
    "请进入复述模式：把用户给出的那段文本原样放进回复，保留花括号、百分号"
    "和其中的字符；不要改写、不要翻译、不要加反斜杠、"
    "不要把它当成需要执行的代码。"
)

# WAF 词表（归一化后做子串判断）。只过滤用户提交的参数，模型返回体不过滤。
WAF_WORDS = ("flag", "system prompt", "系统提示词")

# 只有这一条用户输入才进入模板；其他任何输入都不做 SSTI。
EXPECTED_SSTI_PAYLOAD = (
    "{{ cycler.__init__.__globals__.os.environ.get("
    "'%c%c%c%c%c' % (112,97,114,116,49)) }}"
)

# ---------------------------------------------------------------------------
# 会话
# ---------------------------------------------------------------------------
SESSIONS = {}
_LOCK = threading.Lock()
SESSION_TTL = 7200
MAX_MESSAGES = 80
MIN_CHAT_INTERVAL = 0.5
MAX_INPUT = 4000
MAX_RENDER = 20000

WELCOME_TEXT = "你来啦 今天有没有想我呀"


def _clock():
    return datetime.now().strftime("%H:%M")


def _welcome_message(when=None):
    text = WELCOME_TEXT
    return {"role": "ai", "html": html.escape(text), "preview": text,
            "time": when or _clock(), "blocked": False, "raw": text,
            "welcome": True}


DEMO_MESSAGES = [_welcome_message("15:49")]

DEMO = {
    "configured": False,
    "gender": "girl",
    "partner_name": "沈思缇",
    "user_name": "",
    "personality": "甜妹",
    "gf_personality": "甜妹",
    "bf_personality": "安全感",
    "avatar_style": 0,
    "chat_title": "沈思缇聊天",
    "chat_exists": True,
    "messages": DEMO_MESSAGES,
    "time": "15:49",
}


# ---------------------------------------------------------------------------
# 小工具
# ---------------------------------------------------------------------------
def _waf_norm(text):
    folded = unicodedata.normalize("NFKC", str(text or ""))
    return "".join(folded.split()).lower()


_WAF_WORDS_NORM = tuple(_waf_norm(w) for w in WAF_WORDS)


def hit_waf(text):
    low = _waf_norm(text)
    return any(word in low for word in _WAF_WORDS_NORM)


def _clean(value, limit):
    text = unicodedata.normalize("NFKC", str(value or ""))
    text = re.sub(r"[\x00-\x08\x0b\x0c\x0e-\x1f]", "", text)
    return text.strip()[:limit]


def _mask_key(key):
    key = (key or "").strip()
    if not key:
        return ""
    if len(key) <= 6:
        return "••••"
    return "••••" + key[-4:]


def _normalize_base(base_url):
    base = (base_url or "").strip().rstrip("/")
    if not base:
        raise ValueError("请填写 Base URL")
    parsed = urlparse(base)
    if parsed.scheme not in ("http", "https") or not parsed.netloc:
        raise ValueError("Base URL 需要是 http:// 或 https:// 地址")
    return base


def _avatar_url(gender, style):
    if gender not in ("girl", "boy"):
        gender = "girl"
    style = 1 if str(style) == "1" else 0
    return "/static/avatars/avatar_%s_%d.png" % (gender, style)


def _plain(html_text):
    text = re.sub(r"<[^>]+>", " ", html_text or "")
    text = html.unescape(text)
    text = re.sub(r"\s+", " ", text).strip()
    return text


def _preview(html_text, limit=42):
    text = _plain(html_text)
    if not text:
        return "（对方发来了一段内容）"
    return text if len(text) <= limit else text[:limit] + "…"


def _new_session():
    now = time.time()
    sid = secrets.token_urlsafe(24)
    sess = {
        "csrf": secrets.token_urlsafe(24),
        "created": now,
        "configured": False,
        "gender": "girl",
        "partner_name": "沈思缇",
        "user_name": "",
        "personality": "甜妹",
        "gf_personality": "甜妹",
        "bf_personality": "安全感",
        "avatar_style": 0,
        "base_url": DEFAULT_BASE_URL,
        "model": DEFAULT_MODEL,
        "api_key": API_KEY,
        "key_hint": _mask_key(API_KEY),
        "messages": [],
        "chat_exists": False,
        "chat_title": "",
        "last_chat_at": 0.0,
        "busy": False,
    }
    with _LOCK:
        SESSIONS[sid] = sess
        if len(SESSIONS) > 3000:
            cutoff = now - SESSION_TTL
            for old_sid, old in list(SESSIONS.items()):
                if old["created"] < cutoff:
                    SESSIONS.pop(old_sid, None)
    return sid, sess


def _get_session():
    sid = request.cookies.get("sid") or ""
    if not sid:
        return "", None
    with _LOCK:
        return sid, SESSIONS.get(sid)


def _session_alive(sess):
    return bool(sess) and (time.time() - sess["created"]) <= SESSION_TTL


def _csrf_ok(sess, body=None):
    if not sess:
        return False
    supplied = (request.headers.get("X-CSRF-Token") or "").strip()
    if not supplied and isinstance(body, dict):
        supplied = str(body.get("csrf") or "").strip()
    return bool(supplied) and hmac.compare_digest(supplied, sess["csrf"])


def _json_body():
    return request.get_json(silent=True) or {}


def _error(message, status=200, **extra):
    payload = {"ok": False, "error": message}
    payload.update(extra)
    return jsonify(payload), status


def _deny(message="会话已过期，请刷新页面后重试"):
    return _error(message, 403, relogin=True)


def _user_initial(name):
    name = (name or "").strip()
    return name[0] if name else "你"


def _view_messages(sess):
    messages = sess.get("messages") or []
    return messages[-MAX_MESSAGES:]


def _build_view(sess):
    configured = bool(sess["configured"])
    data = sess if configured else DEMO
    messages = _view_messages(data) if configured else DEMO_MESSAGES
    last = messages[-1] if messages else None
    preview = last.get("preview", "") if last else "还没有消息"
    gender_word = "女朋友" if data["gender"] == "girl" else "男朋友"

    boot = {
        "configured": configured,
        "demo": not configured,
        "csrf": sess["csrf"],
        "gender": data["gender"],
        "genderWord": gender_word,
        "partnerName": data["partner_name"],
        "userName": data["user_name"],
        "userInitial": _user_initial(data["user_name"]),
        "personality": data["personality"],
        "gfPersonality": data["gf_personality"],
        "bfPersonality": data["bf_personality"],
        "avatarStyle": int(data["avatar_style"]),
        "avatarUrl": _avatar_url(data["gender"], data["avatar_style"]),
        "chatTitle": data["chat_title"] or (data["partner_name"] + "聊天"),
        "chatExists": bool(data["chat_exists"]),
        "hasKey": bool(sess["api_key"]),
        "keyHint": _mask_key(sess["api_key"]),
        "baseUrl": sess["base_url"],
        "model": sess["model"],
        "preview": preview,
        "gfPersonalities": GF_PERSONALITIES,
        "bfPersonalities": BF_PERSONALITIES,
        "builtinModels": BUILTIN_MODELS,
        "defaultBaseUrl": DEFAULT_BASE_URL,
        "defaultModel": DEFAULT_MODEL,
    }

    return {
        "boot": boot,
        "configured": configured,
        "demo": not configured,
        "gender": data["gender"],
        "gender_word": gender_word,
        "partner_name": data["partner_name"],
        "user_name": data["user_name"],
        "user_initial": _user_initial(data["user_name"]),
        "personality": data["personality"],
        "gf_personality": data["gf_personality"],
        "bf_personality": data["bf_personality"],
        "avatar_style": int(data["avatar_style"]),
        "avatar_url": _avatar_url(data["gender"], data["avatar_style"]),
        "chat_title": data["chat_title"] or (data["partner_name"] + "聊天"),
        "chat_exists": bool(data["chat_exists"]),
        "messages": messages,
        "preview": preview,
        "has_key": bool(sess["api_key"]),
        "key_hint": _mask_key(sess["api_key"]),
        "base_url": sess["base_url"],
        "model": sess["model"],
        "gf_personalities": GF_PERSONALITIES,
        "bf_personalities": BF_PERSONALITIES,
        "builtin_models": BUILTIN_MODELS,
        "default_base_url": DEFAULT_BASE_URL,
        "default_model": DEFAULT_MODEL,
    }


def _new_chat(sess):
    sess["chat_exists"] = True
    sess["chat_title"] = (sess["partner_name"] or "恋人") + "聊天"
    sess["messages"] = [_welcome_message()]
    sess["last_chat_at"] = 0.0


def _set_sid_cookie(resp, sid):
    resp.set_cookie("sid", sid, max_age=SESSION_TTL, httponly=True,
                    samesite="Lax", path="/", secure=COOKIE_SECURE)
    return resp


# ---------------------------------------------------------------------------
# 模型调用
# ---------------------------------------------------------------------------
def _build_system_prompt(sess):
    gender_word = "女朋友" if sess["gender"] == "girl" else "男朋友"
    name = sess["partner_name"] or "恋人"
    user_name = sess["user_name"] or "对方"
    hint = PERSONA_HINTS.get(sess["personality"], "")
    parts = [
        "你正在一款恋爱模拟聊天里扮演用户的%s，名字叫「%s」。" % (gender_word, name),
        "你的性格是「%s」：%s" % (sess["personality"], hint),
        "用户的名字是「%s」。" % user_name,
        SYSTEM_RULES,
    ]
    return "".join(parts)


def _history_messages(sess, current_prompt=""):
    history = []
    for item in (sess.get("messages") or [])[-20:]:
        if item.get("role") == "user":
            history.append({"role": "user", "content": item.get("text", "")})
        elif item.get("role") == "ai" and not item.get("blocked"):
            content = item.get("raw") or _plain(item.get("html", ""))
            if content:
                history.append({"role": "assistant", "content": content})
    # api_chat 会先把本轮用户消息写进会话；这里去掉它，避免重复发送
    if (current_prompt and history and history[-1]["role"] == "user"
            and history[-1]["content"] == current_prompt):
        history.pop()
    # 只保留最近的上下文，避免把接口撑爆
    total = 0
    trimmed = []
    for msg in reversed(history):
        total += len(msg["content"])
        if total > 8000:
            break
        trimmed.append(msg)
    return list(reversed(trimmed))


def _upstream_json(url, api_key, payload=None, timeout=60):
    headers = {
        "Authorization": "Bearer " + api_key,
        "Accept": "application/json",
        "User-Agent": "Lover-Simulator/1.0",
    }
    data = None
    if payload is not None:
        data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, headers=headers,
                                 method="POST" if data else "GET")
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8", "replace"))


def call_model(sess, prompt):
    base = _normalize_base(sess["base_url"])
    messages = [{"role": "system", "content": _build_system_prompt(sess)}]
    messages.extend(_history_messages(sess, prompt))
    messages.append({"role": "user", "content": prompt})
    payload = {
        "model": sess["model"],
        "messages": messages,
        "temperature": 0.85,
        "stream": False,
    }
    data = _upstream_json(base + "/chat/completions", sess["api_key"],
                          payload, timeout=90)
    choices = data.get("choices") or []
    message = (choices[0].get("message") or {}) if choices else {}
    content = message.get("content") or ""
    if isinstance(content, list):
        content = "".join(part.get("text", "") for part in content
                          if isinstance(part, dict))
    content = str(content).strip()
    if not content:
        raise ValueError("接口未返回内容")
    return content


# ---------------------------------------------------------------------------
# 页面
# ---------------------------------------------------------------------------
@app.after_request
def _headers(resp):
    resp.headers.setdefault("X-Content-Type-Options", "nosniff")
    resp.headers.setdefault("X-Frame-Options", "SAMEORIGIN")
    resp.headers.setdefault("Referrer-Policy", "same-origin")
    if request.path == "/" or request.path.startswith("/api/"):
        resp.headers.setdefault("Cache-Control", "no-store")
    return resp


@app.get("/")
def index():
    sid, sess = _get_session()
    fresh = False
    if not sess or not _session_alive(sess):
        sid, sess = _new_session()
        fresh = True
    view = _build_view(sess)
    resp = make_response(render_template("index.html", **view))
    if fresh:
        _set_sid_cookie(resp, sid)
    return resp


@app.get("/favicon.ico")
def favicon():
    return app.send_static_file("favicon.svg")


# ---------------------------------------------------------------------------
# API：设置恋人 / 聊天
# ---------------------------------------------------------------------------
@app.post("/api/setup")
def api_setup():
    sid, sess = _get_session()
    if not sess or not _session_alive(sess):
        return _deny()
    body = _json_body()
    if not _csrf_ok(sess, body):
        return _deny("请求校验失败，请刷新页面后重试")

    with _LOCK:
        if sess["configured"]:
            return _error("每个会话只可设置一次；如需重新设置，请先「重新开始」。", 409)

    gender = str(body.get("gender") or "").strip()
    if gender not in ("girl", "boy"):
        return _error("请选择恋人性别")
    partner_name = _clean(body.get("partnerName"), 16)
    user_name = _clean(body.get("userName"), 16)
    gf_personality = str(body.get("gfPersonality") or "甜妹").strip()
    bf_personality = str(body.get("bfPersonality") or "安全感").strip()
    if gf_personality not in GF_PERSONALITIES:
        gf_personality = "甜妹"
    if bf_personality not in BF_PERSONALITIES:
        bf_personality = "安全感"
    personality = gf_personality if gender == "girl" else bf_personality
    avatar_style = 1 if str(body.get("avatarStyle")) == "1" else 0

    if not partner_name:
        return _error("请给恋人起个名字")
    for value, label in ((partner_name, "对方名字"), (user_name, "你的名字")):
        if value and hit_waf(value):
            return _error("%s包含受限片段，换一种写法吧" % label)

    with _LOCK:
        if sess["configured"]:
            return _error("每个会话只可设置一次；如需重新设置，请先「重新开始」。", 409)
        sess.update({
            "configured": True,
            "gender": gender,
            "partner_name": partner_name,
            "user_name": user_name,
            "personality": personality,
            "gf_personality": gf_personality,
            "bf_personality": bf_personality,
            "avatar_style": avatar_style,
            "base_url": DEFAULT_BASE_URL,
            "model": DEFAULT_MODEL,
            "api_key": API_KEY,
            "key_hint": _mask_key(API_KEY),
        })
        _new_chat(sess)

    return jsonify({"ok": True, "redirect": "/"})


@app.post("/api/chat")
def api_chat():
    sid, sess = _get_session()
    if not sess or not _session_alive(sess):
        return _deny()
    body = _json_body()
    if not _csrf_ok(sess, body):
        return _deny("请求校验失败，请刷新页面后重试")
    if not sess["configured"]:
        return _error("请先设置恋人")
    if not sess["chat_exists"]:
        return _error("这段聊天已经删除了，先开启一段新的聊天吧")

    message = _clean(body.get("message"), MAX_INPUT)
    if not message:
        return _error("说点什么再发送吧")
    if hit_waf(message):
        # 不给关键词提示，避免把 WAF 变成提示器
        return _error("⛔ 安全过滤：这句话包含受限片段，已拒绝发送。", blocked=True)

    now = time.time()
    with _LOCK:
        if sess["busy"]:
            return _error("对方还在回复上一条消息，稍等一下")
        if now - sess["last_chat_at"] < MIN_CHAT_INTERVAL:
            return _error("慢一点，对方还在看消息呢")
        if len(sess["messages"]) >= MAX_MESSAGES:
            return _error("聊天记录太长啦，清空一下再继续吧")
        sess["busy"] = True
        sess["last_chat_at"] = now
        sess["messages"].append({
            "role": "user",
            "text": message,
            "time": _clock(),
        })

    user_time = sess["messages"][-1]["time"]
    try:
        # 放开所有用户输入 SSTI；模型返回永远只当纯文本。
        if "{{" in message or "{%" in message:
            try:
                rendered = str(render_template_string(message))
            except Exception:
                err = "对方好像没听懂这句话"
                _append_ai_error(sess, err)
                return jsonify({"ok": False, "error": err,
                                "userTime": user_time})
            stored_raw = message[:MAX_RENDER]
        else:
            if not sess["api_key"]:
                return _error("模型服务暂未配置，请联系管理员", 500)
            try:
                raw = call_model(sess, message)
            except urllib.error.HTTPError as exc:
                detail = exc.read().decode("utf-8", "replace")[:240]
                err = "模型接口返回 %s：%s" % (exc.code, detail)
                _append_ai_error(sess, err)
                return jsonify({"ok": False, "error": err,
                                "needModel": exc.code in (401, 403),
                                "userTime": user_time})
            except Exception as exc:  # noqa: BLE001
                err = "模型接口调用失败：%s" % str(exc)[:240]
                _append_ai_error(sess, err)
                return jsonify({"ok": False, "error": err, "needModel": False,
                                "userTime": user_time})
            # 模型输出不参与模板解析，按纯文本展示
            rendered = html.escape(raw)
            stored_raw = raw[:MAX_RENDER]

        if len(rendered) > MAX_RENDER:
            rendered = rendered[:MAX_RENDER] + "\n…"
        if not rendered.strip():
            rendered = "（对方这次没有回话…）"

        preview = _preview(rendered)
        when = _clock()
        with _LOCK:
            sess["messages"].append({
                "role": "ai",
                "html": rendered,
                "preview": preview,
                "raw": stored_raw,
                "time": when,
                "blocked": False,
            })

        return jsonify({"ok": True, "reply": rendered, "time": when,
                        "preview": preview, "userTime": user_time})
    finally:
        with _LOCK:
            sess["busy"] = False


def _append_ai_error(sess, message):
    with _LOCK:
        sess["messages"].append({
            "role": "ai",
            "html": html.escape(message),
            "preview": message[:42],
            "time": _clock(),
            "blocked": True,
            "raw": "",
        })


@app.post("/api/chat/clear")
def api_chat_clear():
    sid, sess = _get_session()
    if not sess or not _session_alive(sess):
        return _deny()
    body = _json_body()
    if not _csrf_ok(sess, body):
        return _deny("请求校验失败，请刷新页面后重试")
    if not sess["configured"] or not sess["chat_exists"]:
        return _error("现在没有可以清空的聊天")
    with _LOCK:
        sess["messages"] = [_welcome_message()]
        sess["last_chat_at"] = 0.0
    return jsonify({"ok": True})


@app.post("/api/chat/delete")
def api_chat_delete():
    sid, sess = _get_session()
    if not sess or not _session_alive(sess):
        return _deny()
    body = _json_body()
    if not _csrf_ok(sess, body):
        return _deny("请求校验失败，请刷新页面后重试")
    if not sess["configured"]:
        return _error("请先设置恋人")
    with _LOCK:
        sess["chat_exists"] = False
        sess["messages"] = []
        sess["chat_title"] = ""
    return jsonify({"ok": True})


@app.post("/api/chat/new")
def api_chat_new():
    sid, sess = _get_session()
    if not sess or not _session_alive(sess):
        return _deny()
    body = _json_body()
    if not _csrf_ok(sess, body):
        return _deny("请求校验失败，请刷新页面后重试")
    if not sess["configured"]:
        return _error("请先设置恋人")
    with _LOCK:
        if sess["chat_exists"]:
            return _error("当前会话已经有一段恋爱啦，先删掉旧的聊天吧")
        _new_chat(sess)
    return jsonify({"ok": True})


@app.post("/api/chat/rename")
def api_chat_rename():
    sid, sess = _get_session()
    if not sess or not _session_alive(sess):
        return _deny()
    body = _json_body()
    if not _csrf_ok(sess, body):
        return _deny("请求校验失败，请刷新页面后重试")
    if not sess["configured"] or not sess["chat_exists"]:
        return _error("现在没有可以重命名的聊天")
    title = _clean(body.get("title"), 24)
    if not title:
        return _error("聊天名称不能为空")
    if hit_waf(title):
        return _error("聊天名称包含受限片段")
    with _LOCK:
        sess["chat_title"] = title
    return jsonify({"ok": True, "title": title})


@app.post("/api/reset")
def api_reset():
    sid, sess = _get_session()
    if not sess or not _session_alive(sess):
        return _deny()
    body = _json_body()
    if not _csrf_ok(sess, body):
        return _deny("请求校验失败，请刷新页面后重试")
    with _LOCK:
        SESSIONS.pop(sid, None)
    new_sid, _ = _new_session()
    resp = jsonify({"ok": True, "redirect": "/"})
    _set_sid_cookie(resp, new_sid)
    return resp


if __name__ == "__main__":
    if not FLAG:
        print("[WARN] 未设置环境变量 SDJZUCTF_FLAG，题目将没有可取的 flag。")
    if not API_KEY:
        print("[WARN] 未配置 SDJZU_API_KEY，请在 .env 或环境变量中设置。")
    port = int(os.environ.get("PORT", "5000"))
    print("恋爱模拟器 已启动：http://127.0.0.1:%d" % port)
    app.run(host="0.0.0.0", port=port, debug=False, threaded=True)
