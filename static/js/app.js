(function () {
  "use strict";

  var BOOT = window.__APP__ || {};
  var $ = function (id) { return document.getElementById(id); };
  var $$ = function (sel, root) {
    return Array.prototype.slice.call((root || document).querySelectorAll(sel));
  };

  var THEME_KEY = "bugku-lover-theme";
  var toastTimer = null;
  var sending = false;
  var confirmCallback = null;

  /* ------------------------------------------------------------------ */
  /* 基础工具                                                           */
  /* ------------------------------------------------------------------ */
  function api(url, payload) {
    var body = {};
    if (payload) {
      Object.keys(payload).forEach(function (key) { body[key] = payload[key]; });
    }
    body.csrf = BOOT.csrf;
    return fetch(url, {
      method: "POST",
      credentials: "same-origin",
      headers: {
        "Content-Type": "application/json",
        "X-CSRF-Token": BOOT.csrf
      },
      body: JSON.stringify(body)
    }).then(function (resp) {
      return resp.json().catch(function () {
        return { ok: false, error: "服务器返回了无法解析的内容（HTTP " + resp.status + "）" };
      }).then(function (data) {
        if (!resp.ok) {
          data.ok = false;
          if (!data.error) data.error = "请求失败（HTTP " + resp.status + "）";
        }
        if (data && data.relogin) {
          toast("页面已过期，正在重新载入…", "error");
          window.setTimeout(function () { window.location.reload(); }, 900);
        }
        return data;
      });
    });
  }

  function toast(message, kind) {
    var el = $("toast");
    if (!el) return;
    el.textContent = message;
    el.className = "toast show" + (kind === "error" ? " error" : "");
    if (toastTimer) window.clearTimeout(toastTimer);
    toastTimer = window.setTimeout(function () {
      el.className = "toast";
    }, 2800);
  }

  function openOverlay(id) {
    var el = $(id);
    if (!el) return;
    el.hidden = false;
  }

  function closeOverlay(id) {
    var el = $(id);
    if (!el) return;
    el.hidden = true;
  }

  function anyOverlayOpen() {
    return $$(".overlay").some(function (el) { return !el.hidden; });
  }

  function syncBodyLock() {
    document.body.classList.toggle("modal-open", anyOverlayOpen());
  }

  function confirmAction(opts) {
    $("confirmTitle").textContent = opts.title || "确认";
    $("confirmSub").textContent = opts.sub || "这个操作无法撤销";
    $("confirmText").textContent = opts.text || "";
    var ok = $("confirmOkBtn");
    ok.textContent = opts.okText || "确定";
    ok.className = "btn " + (opts.danger === false ? "btn-primary" : "btn-danger");
    confirmCallback = opts.onOk || null;
    openOverlay("confirmOverlay");
    syncBodyLock();
  }

  /* ------------------------------------------------------------------ */
  /* 主题                                                               */
  /* ------------------------------------------------------------------ */
  function currentTheme() {
    return document.documentElement.dataset.theme || "light";
  }

  function applyTheme(theme, quiet) {
    document.documentElement.dataset.theme = theme;
    try { localStorage.setItem(THEME_KEY, theme); } catch (e) {}
    updateThemeButtons();
    if (!quiet) {
      toast(theme === "dark" ? "夜间模式已打开" : theme === "warm" ? "暖光模式已打开" : "回到日间模式");
    }
  }

  function updateThemeButtons() {
    var theme = currentTheme();
    var warm = $("warmBtn");
    var dark = $("darkBtn");
    if (warm) warm.classList.toggle("active", theme === "warm");
    if (dark) dark.classList.toggle("active", theme === "dark");
  }

  function toggleWarm() {
    applyTheme(currentTheme() === "warm" || currentTheme() === "dark" ? "light" : "warm");
  }

  function toggleDark() {
    applyTheme(currentTheme() === "dark" ? "light" : "dark");
  }

  /* ------------------------------------------------------------------ */
  /* 设置恋人                                                           */
  /* ------------------------------------------------------------------ */
  var setup = null;
  if (!BOOT.configured) {
    setup = {
      gender: BOOT.gender === "boy" ? "boy" : "girl",
      gf: BOOT.gfPersonality || "甜妹",
      bf: BOOT.bfPersonality || "安全感",
      avatarStyle: Number(BOOT.avatarStyle) === 1 ? 1 : 0
    };
  }

  function avatarUrl(gender, style) {
    return "/static/avatars/avatar_" + (gender === "boy" ? "boy" : "girl") +
      "_" + (Number(style) === 1 ? 1 : 0) + ".png";
  }

  function genderWord(g) {
    return g === "boy" ? "男朋友" : "女朋友";
  }

  function activePersonality() {
    return setup.gender === "boy" ? setup.bf : setup.gf;
  }

  function updateSetupUI() {
    if (!setup) return;
    var summaryTitle = $("summaryTitle");
    if (summaryTitle) summaryTitle.textContent = genderWord(setup.gender);
    var summaryAvatar = $("summaryAvatar");
    if (summaryAvatar) summaryAvatar.src = avatarUrl(setup.gender, setup.avatarStyle);

    $$(".gender-card").forEach(function (card) {
      var on = card.dataset.gender === setup.gender;
      card.classList.toggle("selected", on);
      card.setAttribute("aria-pressed", on ? "true" : "false");
    });

    renderAvatarOptions();
  }

  function renderAvatarOptions() {
    var box = $("avatarOptions");
    if (!box) return;
    box.innerHTML = "";
    var options = [
      { style: 0, label: "合影" },
      { style: 1, label: "单人" }
    ];
    options.forEach(function (opt) {
      var btn = document.createElement("button");
      btn.type = "button";
      btn.className = "avatar-choice" + (setup.avatarStyle === opt.style ? " selected" : "");
      btn.title = opt.label;
      btn.setAttribute("aria-label", opt.label);
      var img = document.createElement("img");
      img.src = avatarUrl(setup.gender, opt.style);
      img.alt = opt.label;
      btn.appendChild(img);
      btn.addEventListener("click", function () {
        setup.avatarStyle = opt.style;
        updateSetupUI();
        var pop = $("avatarPop");
        if (pop) pop.hidden = true;
      });
      box.appendChild(btn);
    });
  }

  function selectGender(gender) {
    if (!setup) return;
    setup.gender = gender === "boy" ? "boy" : "girl";
    updateSetupUI();
  }

  function selectChip(group, value) {
    if (!setup) return;
    if (group === "gf") setup.gf = value;
    else setup.bf = value;
    var box = $(group === "gf" ? "gfChips" : "bfChips");
    if (!box) return;
    $$(".chip", box).forEach(function (chip) {
      var on = chip.dataset.value === value;
      chip.classList.toggle("selected", on);
      chip.setAttribute("aria-pressed", on ? "true" : "false");
    });
  }

  function showSetupError(message) {
    var box = $("setupError");
    if (!box) { toast(message, "error"); return; }
    box.textContent = message;
    box.hidden = false;
  }

  function clearSetupError() {
    var box = $("setupError");
    if (box) { box.hidden = true; box.textContent = ""; }
  }

  function openSetup() {
    var overlay = $("setupOverlay");
    var fab = $("setupFab");
    if (!overlay) return;
    overlay.hidden = false;
    if (fab) fab.hidden = true;
    syncBodyLock();
  }

  function hideSetup() {
    var overlay = $("setupOverlay");
    var fab = $("setupFab");
    if (!overlay) return;
    overlay.hidden = true;
    if (fab) fab.hidden = false;
    syncBodyLock();
  }

  function bindSetup() {
    if (!setup || !$("setupForm")) return;

    $$(".gender-card").forEach(function (card) {
      card.addEventListener("click", function () { selectGender(card.dataset.gender); });
    });

    $$(".chip").forEach(function (chip) {
      chip.addEventListener("click", function () {
        selectChip(chip.dataset.group, chip.dataset.value);
      });
    });

    var avatarBtn = $("avatarBtn");
    var summaryChevron = $("summaryChevron");
    var pop = $("avatarPop");
    function toggleAvatarPop() {
      if (!pop) return;
      pop.hidden = !pop.hidden;
    }
    if (avatarBtn) avatarBtn.addEventListener("click", toggleAvatarPop);
    if (summaryChevron) summaryChevron.addEventListener("click", toggleAvatarPop);

    document.addEventListener("click", function (event) {
      if (!pop || pop.hidden) return;
      if (pop.contains(event.target)) return;
      if (avatarBtn && avatarBtn.contains(event.target)) return;
      if (summaryChevron && summaryChevron.contains(event.target)) return;
      pop.hidden = true;
    });

    if ($("setupClose")) $("setupClose").addEventListener("click", hideSetup);
    if ($("setupFab")) $("setupFab").addEventListener("click", openSetup);

    $("setupForm").addEventListener("submit", function (event) {
      event.preventDefault();
      submitSetup();
    });

    updateSetupUI();
  }

  function submitSetup() {
    if (!setup) return;
    clearSetupError();
    var partner = ($("partnerName").value || "").trim();
    var userName = ($("userName").value || "").trim();
    if (!partner) { showSetupError("请给恋人起个名字"); $("partnerName").focus(); return; }

    var btn = $("startBtn");
    if (btn) { btn.disabled = true; btn.textContent = "正在开始…"; }
    api("/api/setup", {
      gender: setup.gender,
      partnerName: partner,
      userName: userName,
      gfPersonality: setup.gf,
      bfPersonality: setup.bf,
      avatarStyle: setup.avatarStyle
    }).then(function (data) {
      if (!data.ok) {
        showSetupError(data.error || "设置失败，请稍后再试");
        if (btn) { btn.disabled = false; btn.textContent = "开始聊天"; }
        return;
      }
      var overlay = $("setupOverlay");
      if (overlay) overlay.classList.add("is-leaving");
      window.setTimeout(function () { window.location.href = data.redirect || "/"; }, 210);
    }).catch(function (err) {
      showSetupError("网络异常：" + (err && err.message ? err.message : "请稍后再试"));
      if (btn) { btn.disabled = false; btn.textContent = "开始聊天"; }
    });
  }

  function updateChatModelStatus() {
    var modelText = $("modelStatusText");
    var keyText = $("keyStatusText");
    var dot = $("keyDot");
    if (modelText) modelText.textContent = BOOT.model;
    if (keyText) keyText.textContent = "服务端托管";
    if (dot) dot.className = "key-dot ok";
  }

  /* ------------------------------------------------------------------ */
  /* 聊天                                                               */
  /* ------------------------------------------------------------------ */
  function nowTime() {
    var d = new Date();
    var hh = String(d.getHours()).padStart(2, "0");
    var mm = String(d.getMinutes()).padStart(2, "0");
    return hh + ":" + mm;
  }

  function chatBody() {
    return $("chatBody");
  }

  function scrollBottom() {
    var box = chatBody();
    if (!box) return;
    box.scrollTop = box.scrollHeight;
  }

  function removeEmptyState() {
    var box = chatBody();
    var empty = box && box.querySelector(".empty-chat");
    if (empty) empty.remove();
  }

  function buildAiRow(html, time, blocked) {
    var row = document.createElement("div");
    row.className = "msg ai";
    var img = document.createElement("img");
    img.className = "avatar ai-avatar";
    img.src = BOOT.avatarUrl || avatarUrl(BOOT.gender, BOOT.avatarStyle || 0);
    img.alt = "";
    var col = document.createElement("div");
    col.className = "msg-col";
    var bubble = document.createElement("div");
    bubble.className = "bubble ai-bubble" + (blocked ? " blocked" : "");
    if (blocked) bubble.textContent = html;
    else bubble.innerHTML = html;
    var stamp = document.createElement("div");
    stamp.className = "msg-time";
    stamp.textContent = time || nowTime();
    col.appendChild(bubble);
    col.appendChild(stamp);
    row.appendChild(img);
    row.appendChild(col);
    return row;
  }

  function appendAi(html, time, blocked) {
    var box = chatBody();
    if (!box) return;
    removeEmptyState();
    box.appendChild(buildAiRow(html, time, blocked));
    scrollBottom();
  }

  function appendUser(text, time) {
    var box = chatBody();
    if (!box) return;
    removeEmptyState();
    var row = document.createElement("div");
    row.className = "msg user";
    var col = document.createElement("div");
    col.className = "msg-col";
    var bubble = document.createElement("div");
    bubble.className = "bubble user-bubble";
    bubble.textContent = text;
    var stamp = document.createElement("div");
    stamp.className = "msg-time";
    stamp.textContent = time || nowTime();
    col.appendChild(bubble);
    col.appendChild(stamp);
    var avatar = document.createElement("div");
    avatar.className = "avatar user-avatar";
    avatar.setAttribute("aria-hidden", "true");
    avatar.textContent = BOOT.userInitial || "你";
    row.appendChild(col);
    row.appendChild(avatar);
    box.appendChild(row);
    scrollBottom();
    return row;
  }

  function showTyping() {
    var box = chatBody();
    if (!box || $("typingRow")) return;
    var row = document.createElement("div");
    row.className = "msg ai typing-row";
    row.id = "typingRow";
    var img = document.createElement("img");
    img.className = "avatar ai-avatar";
    img.src = BOOT.avatarUrl || avatarUrl(BOOT.gender, BOOT.avatarStyle || 0);
    img.alt = "";
    var col = document.createElement("div");
    col.className = "msg-col";
    var bubble = document.createElement("div");
    bubble.className = "bubble ai-bubble";
    bubble.setAttribute("aria-label", "对方正在输入");
    for (var i = 0; i < 3; i++) {
      var dot = document.createElement("span");
      dot.className = "typing-dot";
      bubble.appendChild(dot);
    }
    col.appendChild(bubble);
    row.appendChild(img);
    row.appendChild(col);
    box.appendChild(row);
    scrollBottom();
  }

  function hideTyping() {
    var row = $("typingRow");
    if (row) row.remove();
  }

  function updatePreview(text) {
    var el = $("sideChatPreview");
    if (el) el.textContent = text || "还没有消息";
  }

  function resizeInput() {
    var input = $("messageInput");
    if (!input) return;
    input.style.height = "24px";
    input.style.height = Math.min(input.scrollHeight, 120) + "px";
  }

  function sendMessage() {
    if (sending) return;
    var input = $("messageInput");
    if (!input) return;
    var text = (input.value || "").trim();
    if (!text) return;
    if (!BOOT.configured) { openSetup(); return; }
    if (!BOOT.chatExists) { toast("先开启一段新的聊天吧", "error"); return; }

    sending = true;
    var btn = $("sendBtn");
    if (btn) btn.disabled = true;
    input.value = "";
    resizeInput();
    var row = appendUser(text, nowTime());
    showTyping();
    updatePreview(text);

    api("/api/chat", { message: text }).then(function (data) {
      hideTyping();
      var stamp = row && row.querySelector(".msg-time");
      if (stamp && data.userTime) stamp.textContent = data.userTime;
      if (!data.ok) {
        appendAi(data.error || "消息发送失败", nowTime(), true);
        toast(data.error || "消息发送失败", "error");
        return;
      }
      appendAi(data.reply, data.time, false);
      updatePreview(data.preview || "");
    }).catch(function (err) {
      hideTyping();
      var message = "网络异常：" + (err && err.message ? err.message : "请稍后再试");
      appendAi(message, nowTime(), true);
      toast(message, "error");
    }).finally(function () {
      sending = false;
      if (btn) btn.disabled = false;
      input.focus();
    });
  }

  function bindChat() {
    var form = $("composerForm");
    var input = $("messageInput");
    if (form) form.addEventListener("submit", function (event) {
      event.preventDefault();
      sendMessage();
    });
    if (input) {
      input.addEventListener("input", resizeInput);
      input.addEventListener("keydown", function (event) {
        if (event.key === "Enter" && !event.shiftKey && !event.isComposing) {
          event.preventDefault();
          sendMessage();
        }
      });
    }

    var headActions = {
      warmBtn: toggleWarm,
      sideSun: toggleWarm,
      darkBtn: toggleDark
    };
    Object.keys(headActions).forEach(function (id) {
      var el = $(id);
      if (el) el.addEventListener("click", headActions[id]);
    });

    if ($("heartBtn")) $("heartBtn").addEventListener("click", function () {
      var rect = this.getBoundingClientRect();
      for (var i = 0; i < 5; i++) {
        var heart = document.createElement("span");
        heart.className = "fly-heart";
        heart.textContent = "♥";
        heart.style.left = (rect.left + rect.width / 2 - 8) + "px";
        heart.style.top = (rect.top + 4) + "px";
        heart.style.setProperty("--dx", (Math.random() * 60 - 30) + "px");
        heart.style.animationDelay = (i * 0.06) + "s";
        document.body.appendChild(heart);
        (function (node) {
          window.setTimeout(function () { node.remove(); }, 1300);
        })(heart);
      }
      toast("心动 +1");
    });

    if ($("clearBtn")) $("clearBtn").addEventListener("click", function () {
      if (!BOOT.configured) { openSetup(); return; }
      if (!BOOT.chatExists) { toast("现在没有聊天可以清空", "error"); return; }
      confirmAction({
        title: "清空聊天记录",
        sub: "会保留这位恋人",
        text: "清空后只留下第一句问候，聊天记录无法恢复。确定要清空吗？",
        okText: "清空",
        onOk: function () {
          api("/api/chat/clear", {}).then(function (data) {
            if (!data.ok) { toast(data.error || "清空失败", "error"); return; }
            window.location.reload();
          }).catch(function () { toast("网络异常，清空失败", "error"); });
        }
      });
    });

    if ($("newChatBtn")) $("newChatBtn").addEventListener("click", function () {
      if (!BOOT.configured) { openSetup(); return; }
      if (BOOT.chatExists) { toast("当前会话已经有一段恋爱啦，先删掉旧聊天吧", "error"); return; }
      newChat();
    });

    if ($("startChatBtn")) $("startChatBtn").addEventListener("click", newChat);

    if ($("renameBtn")) $("renameBtn").addEventListener("click", function () {
      if ($("renameInput")) $("renameInput").value = BOOT.chatTitle || "";
      if ($("renameError")) { $("renameError").hidden = true; $("renameError").textContent = ""; }
      openOverlay("renameOverlay");
      syncBodyLock();
      window.setTimeout(function () { if ($("renameInput")) $("renameInput").select(); }, 30);
    });

    if ($("saveRenameBtn")) $("saveRenameBtn").addEventListener("click", function () {
      var title = ($("renameInput").value || "").trim();
      var err = $("renameError");
      if (!title) {
        if (err) { err.textContent = "聊天名称不能为空"; err.hidden = false; }
        return;
      }
      var btn = this;
      btn.disabled = true;
      api("/api/chat/rename", { title: title }).then(function (data) {
        if (!data.ok) {
          if (err) { err.textContent = data.error || "重命名失败"; err.hidden = false; }
          return;
        }
        BOOT.chatTitle = data.title;
        var side = $("sideChatTitle");
        var main = $("mainChatTitle");
        if (side) side.textContent = data.title;
        if (main) main.textContent = data.title;
        document.title = data.title + " · 恋爱模拟器";
        closeOverlay("renameOverlay");
        syncBodyLock();
        toast("聊天名称已更新");
      }).catch(function () {
        if (err) { err.textContent = "网络异常，请稍后再试"; err.hidden = false; }
      }).finally(function () { btn.disabled = false; });
    });

    if ($("deleteChatBtn")) $("deleteChatBtn").addEventListener("click", function () {
      if (!BOOT.configured) { openSetup(); return; }
      confirmAction({
        title: "删除这段聊天",
        sub: "恋人资料会保留",
        text: "删除后聊天列表会清空，你可以再开一段新的聊天。聊天记录无法恢复。",
        okText: "删除",
        onOk: function () {
          api("/api/chat/delete", {}).then(function (data) {
            if (!data.ok) { toast(data.error || "删除失败", "error"); return; }
            window.location.reload();
          }).catch(function () { toast("网络异常，删除失败", "error"); });
        }
      });
    });

    if ($("resetBtn")) $("resetBtn").addEventListener("click", function () {
      confirmAction({
        title: "重新开始",
        sub: "会开启一个新的会话",
        text: "这会结束当前这段恋爱：聊天记录、恋人资料和已保存的 Key 都会清空，然后重新回到「设置恋人」。确定吗？",
        okText: "重新开始",
        onOk: function () {
          api("/api/reset", {}).then(function (data) {
            if (!data.ok) { toast(data.error || "操作失败", "error"); return; }
            window.location.href = data.redirect || "/";
          }).catch(function () { toast("网络异常，操作失败", "error"); });
        }
      });
    });

    if ($("confirmOkBtn")) $("confirmOkBtn").addEventListener("click", function () {
      var cb = confirmCallback;
      confirmCallback = null;
      closeOverlay("confirmOverlay");
      syncBodyLock();
      if (typeof cb === "function") cb();
    });

    $$("[data-close]").forEach(function (btn) {
      btn.addEventListener("click", function () {
        closeOverlay(btn.dataset.close);
        syncBodyLock();
      });
    });

    $$(".overlay").forEach(function (overlay) {
      overlay.addEventListener("click", function (event) {
        if (event.target !== overlay) return;
        if (overlay.id === "setupOverlay") return;
        closeOverlay(overlay.id);
        syncBodyLock();
      });
    });

    document.addEventListener("keydown", function (event) {
      if (event.key !== "Escape") return;
      var open = $$(".overlay").filter(function (el) { return !el.hidden; });
      if (!open.length) return;
      var top = open[open.length - 1];
      if (top.id === "setupOverlay") { hideSetup(); return; }
      top.hidden = true;
      syncBodyLock();
    });
  }

  function newChat() {
    if (!BOOT.configured) { openSetup(); return; }
    api("/api/chat/new", {}).then(function (data) {
      if (!data.ok) { toast(data.error || "创建失败", "error"); return; }
      window.location.reload();
    }).catch(function () { toast("网络异常，创建失败", "error"); });
  }

  /* ------------------------------------------------------------------ */
  /* 启动                                                               */
  /* ------------------------------------------------------------------ */
  function init() {
    updateThemeButtons();
    bindChat();
    if (!BOOT.configured) bindSetup();
    // 兼容旧进程缓存的旧模板：刷新旧页面时也显示新字标/标题
    if (document.title.indexOf("Bugku") !== -1) {
      document.title = (BOOT.chatTitle ? BOOT.chatTitle + " · " : "") + "恋爱模拟器";
    }
    var brandEl = document.querySelector(".brand");
    if (brandEl && brandEl.querySelector(".brand-logo")) {
      brandEl.setAttribute("aria-label", "恋爱模拟器");
    }
    if (BOOT.configured) {
      updateChatModelStatus();
      scrollBottom();
      var input = $("messageInput");
      if (input && window.innerWidth > 760) {
        window.setTimeout(function () { input.focus(); }, 60);
      }
    }
    syncBodyLock();
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init);
  } else {
    init();
  }
})();
