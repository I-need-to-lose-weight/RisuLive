import Foundation

/// Injected into the PocketRisu page at document start (main frame only).
///
/// The page announces every chat generation itself with `pocketrisu:generation`
/// events (src/ts/generationEvents.ts), whatever carries the request — model
/// preset, server job or plugin provider. This script forwards them to the app.
///
/// A page built before those events existed is watched through its calls to
/// the server's model-job API (`/api/model-jobs…`) instead:
///   start    — POST /api/model-jobs (kind main) answered with a job id,
///              or a running main job found in GET /api/model-jobs?active=1
///              (a generation picked up again after the page reloaded)
///   progress — text parsed out of a copy of the job's journal stream
///   end      — claim (done / failed), DELETE (stopped), or a terminal status
///
/// Nothing the page does is changed: responses are cloned, never consumed.
enum BridgeScript {
    static func source(strongKeepAlive: Bool, allowedOrigin: String, options: NotificationOptions) -> String {
        let escapedOrigin = allowedOrigin
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return """
        \(options.script)
        window.__pocketRisuStrongKeepAlive = \(strongKeepAlive ? "true" : "false");
        window.__pocketRisuAllowedOrigin = "\(escapedOrigin)";
        """ + "\n" + body
    }

    private static let body = #"""
(() => {
  if (window.__pocketRisuAllowedOrigin && location.origin !== window.__pocketRisuAllowedOrigin) return;
  if (window.__pocketRisuBridge) return;
  window.__pocketRisuBridge = true;
  // Ask the page for progress (it reads the answer from the chat).
  window.__pocketRisuNative = true;

  const post = (msg) => {
    if (msg.type === 'end') portraits.delete(msg.jobId);
    if (window.__risuPreview === false && 'preview' in msg) msg.preview = '';
    try { window.webkit.messageHandlers.pocketrisu.postMessage(msg); } catch (e) {}
  };

  // Snapshot only the visible sender portrait. A body image, user portrait or
  // another chat's avatar must never be a fallback for a missing character.
  const portraits = new Map();
  const portraitSource = (title) => {
    const rows = [...document.querySelectorAll('.risu-chat')];
    const candidates = new Set();
    for (const row of rows) {
      const icon = row.querySelector('.shadow-lg.bg-textcolor2[style], [data-character-avatar]');
      if (!icon || icon.closest('.chattext') || !icon.getClientRects().length) continue;
      const label = row.querySelector('.chat-width.text-xl > span, span.text-lg, span.text-xl, h2');
      const name = label ? label.textContent.trim() : '';
      if (title && name && name !== title) continue;
      const isChar = row.dataset.role === 'char' || row.dataset.chatIndex === '-1' ||
        row.querySelector('.button-icon-reroll, .rounded-tl-none') || (title && name === title);
      if (!isChar || row.dataset.role === 'user' || row.querySelector('.rounded-tr-none')) continue;
      const css = getComputedStyle(icon).backgroundImage;
      const match = /^url\(["']?(.*?)["']?\)$/.exec(css);
      const src = icon.currentSrc || (match && match[1]);
      if (!src || src.includes('/none.webp')) continue;
      const url = new URL(src, location.href);
      if (url.origin === location.origin || url.protocol === 'data:') candidates.add(url.href);
    }
    return candidates.size === 1 ? candidates.values().next().value : null;
  };

  const sendPortrait = async (jobId, title) => {
    if (!window.__risuAvatar) return;
    const token = {};
    portraits.set(jobId, token);
    try {
      const src = portraitSource(title);
      if (!src) return;
      const img = new Image();
      img.src = src;
      await img.decode();
      if (!window.__risuAvatar || portraits.get(jobId) !== token) return;
      const side = Math.min(img.naturalWidth, img.naturalHeight);
      if (!side) return;
      const canvas = document.createElement('canvas');
      canvas.width = canvas.height = 48;
      canvas.getContext('2d').drawImage(img, (img.naturalWidth-side)/2, (img.naturalHeight-side)/2,
        side, side, 0, 0, 48, 48);
      for (const quality of [0.72, 0.5, 0.32]) {
        const jpeg = canvas.toDataURL('image/jpeg', quality).split(',')[1];
        if (jpeg && jpeg.length <= 2000) {
          post({ type: 'avatar', jobId, jpeg });
          break;
        }
      }
    } catch (e) {
      // Missing, unsupported or cross-origin portrait: keep the phase icon.
    } finally {
      if (portraits.get(jobId) === token) portraits.delete(jobId);
    }
  };

  // Stock server jobs, keyed by jobId.
  const jobs = new Map();
  const TAIL = 280;

  // The page announces generations itself: the job watch below stays out.
  const pageAnnounces = () => window.__pocketRisuGenerationEvents === true;

  const hasActiveModelJob = () => {
    for (const j of jobs.values()) if (!j.ended) return true;
    return false;
  };

  const mainJobStage = () => (domWatch.currentStage() === 4 ? 4 : 3);

  const track = (jobId, model, auth, createdHere = false) => {
    if (!jobId || pageAnnounces()) return;
    const existing = jobs.get(jobId);
    if (existing) {
      if (!existing.ended && auth) existing.auth = auth;
      return;
    }
    if (domWatch.isActive()) domWatch.yieldToModelJob();
    jobs.set(jobId, { auth, chars: 0, tail: '', thought: false, lastStatus: 'running',
                      upstreamFailed: false, ended: false, sentAt: 0, timer: null });
    post({ type: 'start', jobId, model: model || '', stage: mainJobStage() });
    if (createdHere && domWatch.currentStage()) sendPortrait(jobId, '');
    keepAlive.update();
  };

  const sendProgress = (jobId, force) => {
    const job = jobs.get(jobId);
    if (!job || job.ended) return;
    const now = Date.now();
    if (!force && now - job.sentAt < 800) {
      if (!job.timer) job.timer = setTimeout(() => { job.timer = null; sendProgress(jobId, true); }, 800);
      return;
    }
    job.sentAt = now;
    const stage = mainJobStage();
    post({
      type: 'progress',
      jobId,
      chars: job.chars,
      preview: job.tail,
      thinking: job.thought && job.chars === 0,
      extras: stage === 4,
      stage,
    });
  };

  const end = (jobId, status) => {
    const job = jobs.get(jobId);
    if (!job || job.ended) return;
    job.ended = true;
    job.auth = null;
    domWatch.ignoreCurrentSpinner();
    if (job.timer) { clearTimeout(job.timer); job.timer = null; }
    post({ type: 'end', jobId, status, chars: job.chars, preview: job.tail });
    keepAlive.update();
    setTimeout(() => jobs.delete(jobId), 60000);
  };

  // ---- answer text out of provider payloads (OpenAI, Anthropic, Gemini, Responses API) ----
  const extract = (obj, out) => {
    if (!obj || typeof obj !== 'object') return;
    if (Array.isArray(obj)) { for (const o of obj) extract(o, out); return; }

    if (Array.isArray(obj.choices)) {
      for (const c of obj.choices) {
        const d = c && (c.delta || c.message);
        if (!d) continue;
        if (typeof d.content === 'string') out.text += d.content;
        else if (Array.isArray(d.content)) for (const p of d.content) if (p && typeof p.text === 'string') out.text += p.text;
        if (d.reasoning_content || d.reasoning) out.thought = true;
      }
    }
    if (obj.type === 'content_block_delta' && obj.delta) {
      if (typeof obj.delta.text === 'string') out.text += obj.delta.text;
      if (typeof obj.delta.thinking === 'string') out.thought = true;
    }
    if (obj.type === 'message' && Array.isArray(obj.content)) {
      for (const b of obj.content) {
        if (b && b.type === 'text' && typeof b.text === 'string') out.text += b.text;
        else if (b && (b.type === 'thinking' || b.type === 'output_text') && typeof b.text === 'string') {
          if (b.type === 'output_text') out.text += b.text; else out.thought = true;
        }
      }
    }
    if (typeof obj.type === 'string') {
      if (obj.type === 'response.output_text.delta' && typeof obj.delta === 'string') out.text += obj.delta;
      if (obj.type.startsWith('response.reasoning')) out.thought = true;
    }
    if (Array.isArray(obj.output)) {
      for (const item of obj.output) {
        if (item && item.type === 'message' && Array.isArray(item.content)) {
          for (const p of item.content) if (p && typeof p.text === 'string') out.text += p.text;
        }
      }
    }
    const cands = obj.candidates || (obj.response && obj.response.candidates);
    if (Array.isArray(cands)) {
      for (const c of cands) {
        const parts = c && c.content && c.content.parts;
        if (!Array.isArray(parts)) continue;
        for (const p of parts) {
          if (!p) continue;
          if (p.thought) { out.thought = true; continue; }
          if (typeof p.text === 'string') out.text += p.text;
        }
      }
    }
  };

  const addText = (job, text) => {
    if (!text) return;
    job.chars += text.length;
    job.tail = (job.tail + text).slice(-TAIL);
  };

  /** Reads a clone of one journal connection. The journal replays from byte 0
   *  on every attach, so each connection starts the count over. */
  const readStream = async (jobId, res) => {
    const job = jobs.get(jobId);
    if (!job || !res.body) return;
    job.chars = 0; job.tail = ''; job.thought = false;
    const reader = res.body.getReader();
    const decoder = new TextDecoder();
    let pending = '';
    let sawSse = false;
    let whole = '';
    const handleLine = (line) => {
      const m = /^data:\s?(.*)$/.exec(line);
      if (!m) return;
      sawSse = true;
      const data = m[1].trim();
      if (!data || data === '[DONE]') return;
      try {
        const out = { text: '', thought: false };
        extract(JSON.parse(data), out);
        if (out.thought) job.thought = true;
        addText(job, out.text);
      } catch (e) {}
    };
    try {
      while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        const chunk = decoder.decode(value, { stream: true });
        if (!sawSse && whole.length < 8000000) whole += chunk;
        pending += chunk;
        const lines = pending.split(/\r?\n/);
        pending = lines.pop();
        for (const line of lines) handleLine(line);
        sendProgress(jobId, false);
      }
      const flush = decoder.decode();
      if (flush) {
        if (!sawSse && whole.length < 8000000) whole += flush;
        pending += flush;
      }
      if (pending) handleLine(pending);
      if (!sawSse && whole) {
        try {
          const out = { text: '', thought: false };
          extract(JSON.parse(whole), out);
          job.chars = 0; job.tail = '';
          if (out.thought) job.thought = true;
          addText(job, out.text);
        } catch (e) {}
      }
      sendProgress(jobId, true);
    } catch (e) {
      // the page's own copy decides what a broken connection means
    }
  };

  // ---- keep the page itself awake while a generation runs (optional) ----
  // Web Audio, not an <audio> element: a media element registers as
  // "Now Playing" and takes a second bubble in the Dynamic Island.
  const keepAlive = (() => {
    let ctx = null, source = null;
    const running = () => {
      if (announced.size > 0) return true;
      if (domWatch.isActive()) return true;
      for (const j of jobs.values()) if (!j.ended) return true;
      return false;
    };
    const start = () => {
      const AC = window.AudioContext || window.webkitAudioContext;
      if (!AC) return;
      if (!ctx) {
        ctx = new AC();
        ctx.addEventListener('statechange', () => {
          if (ctx && ctx.state !== 'running' && running() && window.__pocketRisuStrongKeepAlive) {
            ctx.resume().catch(() => {});
          }
        });
      }
      if (!source) {
        // 20 Hz sine at 0.002 (~ -57 dBFS): below human hearing, safely above
        // silence detection thresholds so background timers stay unthrottled.
        const sr = ctx.sampleRate;
        const buffer = ctx.createBuffer(1, sr, sr);
        const data = buffer.getChannelData(0);
        const omega = 2 * Math.PI * 20 / sr;
        for (let i = 0; i < data.length; i++) data[i] = Math.sin(omega * i) * 0.002;
        source = ctx.createBufferSource();
        source.buffer = buffer;
        source.loop = true;
        source.connect(ctx.destination);
        source.start();
      }
      ctx.resume().catch(() => {});
    };
    const stop = () => {
      if (source) { try { source.stop(); } catch (e) {} source.disconnect(); source = null; }
      if (ctx) ctx.suspend().catch(() => {});
    };
    return {
      isRunning: running,
      update() {
        if (!window.__pocketRisuStrongKeepAlive) return;
        try { running() ? start() : stop(); } catch (e) {}
      }
    };
  })();

  // ---- background rAF fallback while generating ----
  // PocketRisu coalesces streaming chunks through requestAnimationFrame, which
  // WebKit pauses while the app is backgrounded/locked. Without this shim,
  // chat.message stays empty until streaming finishes right before Lightboard.
  (() => {
    const origRAF = window.requestAnimationFrame ? window.requestAnimationFrame.bind(window) : null;
    const origCAF = window.cancelAnimationFrame ? window.cancelAnimationFrame.bind(window) : null;
    if (!origRAF || !origCAF) return;
    let nextId = 1;
    const pending = new Map(); // syntheticId -> { kind: 'raf'|'timer', realId, cb }
    window.requestAnimationFrame = (cb) => {
      if (typeof cb !== 'function') return origRAF(cb);
      const id = nextId++;
      if (document.hidden && keepAlive.isRunning()) {
        const realId = setTimeout(() => {
          pending.delete(id);
          cb(performance.now());
        }, 125);
        pending.set(id, { kind: 'timer', realId, cb });
      } else {
        const realId = origRAF((ts) => {
          pending.delete(id);
          cb(ts);
        });
        pending.set(id, { kind: 'raf', realId, cb });
      }
      return id;
    };
    window.cancelAnimationFrame = (id) => {
      const entry = pending.get(id);
      if (!entry) return origCAF(id);
      pending.delete(id);
      if (entry.kind === 'timer') clearTimeout(entry.realId);
      else origCAF(entry.realId);
    };
    document.addEventListener('visibilitychange', () => {
      if (!document.hidden || !keepAlive.isRunning()) return;
      for (const [id, entry] of Array.from(pending.entries())) {
        if (entry.kind !== 'raf') continue;
        origCAF(entry.realId);
        const realId = setTimeout(() => {
          pending.delete(id);
          entry.cb(performance.now());
        }, 125);
        pending.set(id, { kind: 'timer', realId, cb: entry.cb });
      }
    });
  })();

  // ---- generations the page announces ----
  const announced = new Set();
  window.addEventListener('pocketrisu:generation', (event) => {
    const d = event.detail;
    if (!d || typeof d.id !== 'string') return;
    const jobId = 'chat:' + d.id;
    if (d.type === 'start') {
      announced.add(d.id);
      post({ type: 'start', jobId, model: d.model || '', title: d.title || '', stage: d.stage || 0 });
      if (d.title) sendPortrait(jobId, d.title);
    } else if (d.type === 'progress') {
      post({ type: 'progress', jobId, chars: d.chars || 0, preview: d.preview || '', thinking: !!d.thinking, extras: !!d.extras, stage: d.stage || 0 });
    } else if (d.type === 'end') {
      announced.delete(d.id);
      post({ type: 'end', jobId, status: d.status, chars: d.chars || 0, preview: d.preview || '' });
    }
    keepAlive.update();
  });

  // ---- fetch hook ----
  const origFetch = window.fetch.bind(window);

  // Keep WebKit's link and text menus. Only images inside chat bodies
  // participate, never profile pictures, buttons or sidebar thumbnails.
  const chatImage = '.risu-chat .chattext img';
  let holdTimer = 0;
  const cancelHold = () => { clearTimeout(holdTimer); holdTimer = 0; };
  document.addEventListener('touchstart', (e) => {
    cancelHold();
    const img = e.target;
    if (!e.isTrusted || e.touches.length !== 1 || !img.matches?.(chatImage) ||
        img.closest('a,button,[role="button"]') || !img.naturalWidth) return;
    const src = img.currentSrc || img.src;
    if (!/^(blob:|data:image\/|https?:)/i.test(src)) return;
    const {clientX: x, clientY: y} = e.touches[0];
    const moved = (m) => {
      const t = m.touches[0];
      if (!t || Math.hypot(t.clientX - x, t.clientY - y) > 10) cancelHold();
    };
    document.addEventListener('touchmove', moved, {passive:true});
    const reset = () => {
      cancelHold();
      document.removeEventListener('touchmove', moved);
      document.removeEventListener('touchend', reset, true);
      document.removeEventListener('touchcancel', reset, true);
    };
    document.addEventListener('touchend', reset, true);
    document.addEventListener('touchcancel', reset, true);
    holdTimer = setTimeout(() => {
      if (!img.isConnected || (img.currentSrc || img.src) !== src) return;
      const key = Math.random().toString(36).slice(2);
      window.__risuReadImage = async (requested) => {
        if (key !== requested || !img.isConnected || (img.currentSrc || img.src) !== src) return null;
        const response = await origFetch(src, {credentials:'same-origin'});
        const limit = 20 * 1024 * 1024;
        if (!response.ok || Number(response.headers.get('content-length')) > limit) return null;
        const data = await response.blob();
        if (data.size > limit) return null;
        return new Promise((resolve, reject) => {
          const reader = new FileReader();
          reader.onerror = reject;
          reader.onload = () => resolve(reader.result.split(',')[1]);
          reader.readAsDataURL(data);
        });
      };
      post({type:'save-image', key});
    }, 550);
  }, {capture:true, passive:true});
  document.addEventListener('DOMContentLoaded', () => {
    const style = document.createElement('style');
    style.textContent = '.risu-chat .chattext img:not(a img, button img, [role="button"] img) {-webkit-touch-callout:none}';
    document.head.appendChild(style);
  }, {once:true});

  const pathOf = (input) => {
    try {
      const raw = typeof input === 'string' ? input : (input instanceof URL ? input.href : input.url);
      const u = new URL(raw, location.href);
      return u.origin === location.origin ? u.pathname : null;
    } catch (e) { return null; }
  };
  const methodOf = (input, init) =>
    String((init && init.method) || (input && typeof input === 'object' && input.method) || 'GET').toUpperCase();

  // The page can open the stream or claim a job as soon as it reads the
  // metadata. Finish registering the small JSON response first. The original
  // body remains available to the page, even when the clone fails to parse.
  const observeMetadata = async (res, consume) => {
    try { consume(await res.clone().json()); } catch (e) {}
    return res;
  };

  window.fetch = function (input, init) {
    const path = pathOf(input);
    const promise = origFetch(input, init);
    if (pageAnnounces() || !path || !/^\/api\/model-jobs(?:\/|$)/.test(path)) return promise;
    const method = methodOf(input, init);
    const rest = path.slice('/api/model-jobs'.length).split('/').filter(Boolean);

    try {
      // Stock servers require the same job authorization for notification
      // stops as for page requests. Keep it in this page only while active.
      const headers = (init && init.headers) || (input && input.headers);
      const auth = headers ? new Headers(headers).get('risu-auth') : null;
      if (rest.length === 0 && method === 'POST') {
        let req = null;
        try { req = JSON.parse(init && typeof init.body === 'string' ? init.body : 'null'); } catch (e) {}
        if (req && (req.kind || 'main') === 'main') {
          const model = req.modelLabel || req.model;
          return promise.then((res) => {
            if (!res.ok && res.status !== 409) return res;
            return observeMetadata(res, (j) => track(j && j.jobId, model, auth, res.ok));
          });
        }
      } else if (rest.length === 0 && method === 'GET') {
        return promise.then((res) => {
          if (!res.ok) return res;
          return observeMetadata(res, (j) => {
            for (const job of (j && j.jobs) || []) {
              if (job.kind === 'main' && job.status === 'running') track(job.id, job.modelLabel || job.model, auth);
            }
          });
        });
      }

      const id = rest[0];
      const job = jobs.get(id);
      if (!job || job.ended) return promise;
      if (auth) job.auth = auth;
      if (rest.length === 2 && rest[1] === 'stream' && method === 'GET') {
        promise.then((res) => {
          if (job.ended) return;
          const up = Number(res.headers.get('x-model-job-upstream-status'));
          if (up >= 400) job.upstreamFailed = true;
          if (res.ok) job.reading = readStream(id, res.clone());
        }).catch(() => {});
      } else if (rest.length === 2 && rest[1] === 'claim' && method === 'POST') {
        promise.catch(() => null).then(async (res) => {
          // A failed claim alone proves nothing. The page may already have
          // confirmed a terminal status via GET before its collection request.
          const confirmed = job.lastStatus === 'done' || job.lastStatus === 'failed';
          if (job.ended || (!confirmed && (!res || !res.ok || res.redirected))) return;
          // Give the clone time to drain, but don't keep a stalled reader alive indefinitely.
          if (job.reading) await Promise.race([job.reading, new Promise((r) => setTimeout(r, 1500))]);
          if (!job.ended) end(id, job.lastStatus === 'failed' || job.upstreamFailed ? 'failed' : 'done');
        }).catch(() => {});
      } else if (rest.length === 1 && method === 'DELETE') {
        promise.then((res) => {
          if (res.ok && !res.redirected && !job.ended) end(id, 'stopped');
        }).catch(() => {});
      } else if (rest.length === 1 && method === 'GET') {
        return promise.then((res) => {
          if (!res.ok) return res;
          return observeMetadata(res, (j) => {
            const status = j && (j.status || (j.job && j.job.status));
            if (!status || job.ended) return;
            job.lastStatus = status;
            if (status === 'aborted') end(id, 'stopped');
          });
        });
      }
    } catch (e) {}
    return promise;
  };

  // ---- Tier 3: Stock PocketRisu DOM observer fallback ----
  const domWatch = (() => {
    let seq = 0;
    let ignoredSpinner = null;
    let active = null;

    const findSpinner = () => document.querySelector('button[aria-labelledby="cancel"] .loadmove');
    const stageOf = (el) => {
      if (!el || !el.className) return 0;
      const m = /chat-process-stage-([1-4])/.exec(String(el.className));
      return m ? Number(m[1]) : 0;
    };
    const currentStage = () => stageOf(findSpinner());

    const readNewestChat = () => {
      const nodes = document.querySelectorAll('.risu-chat');
      if (!nodes.length) return { idx: -1, text: '', name: '', hasThoughts: false, hasError: false };
      let best = nodes[nodes.length - 1];
      let bestIdx = -1;
      for (const el of nodes) {
        const rawIdx = el.getAttribute('data-chat-index');
        const idx = rawIdx !== null ? Number(rawIdx) : -1;
        if (!Number.isNaN(idx) && idx >= bestIdx) { bestIdx = idx; best = el; }
      }
      const hasError = !!best.querySelector('.risu-error, .x-risu-risu-error');
      const bodyEl = best.querySelector('.chattext') || best;
      const hasThoughts = !!bodyEl.querySelector('details');
      let text = '';
      try {
        const clone = bodyEl.cloneNode(true);
        clone.querySelectorAll('details, .risu-error, .x-risu-risu-error, script, style, button').forEach((n) => n.remove());
        text = (clone.textContent || '').replace(/\s+/g, ' ').trim();
      } catch (e) {}
      let name = '';
      const nameEl = best.querySelector('span.text-lg, span.text-xl');
      if (nameEl) name = (nameEl.textContent || '').trim();
      return { idx: bestIdx, text, name, hasThoughts, hasError };
    };

    const readCharacterTitle = () => {
      try {
        const nodes = document.querySelectorAll('.risu-chat');
        for (let i = nodes.length - 1; i >= 0; i--) {
          const el = nodes[i];
          const nameEl = el.querySelector('span.text-lg, span.text-xl');
          const n = nameEl ? (nameEl.textContent || '').trim() : '';
          if (n && !el.querySelector('.justify-end')) return n;
        }
      } catch (e) {}
      return '';
    };

    const emitProgress = (force) => {
      if (!active) return;
      const spinner = findSpinner();
      // During the completion grace period the spinner is gone. Keep the last
      // phase so post-processing never jumps back to writing before completion.
      const rawStage = stageOf(spinner) || active.lastStage;
      const latest = readNewestChat();
      const isNewMsg = latest.idx > active.baseIdx || (latest.idx === active.baseIdx && latest.text !== active.baseText);
      const text = isNewMsg ? latest.text : '';
      const thinking = isNewMsg && latest.hasThoughts && text.length === 0;
      const extras = rawStage === 4;
      const stage = extras ? 4 : ((text.length > 0 || thinking) && rawStage < 3 ? 3 : rawStage);
      if (!force && text.length === active.lastChars && stage === active.lastStage && thinking === active.lastThinking) return;
      active.lastChars = text.length;
      active.lastStage = stage;
      active.lastThinking = thinking;
      post({
        type: 'progress',
        jobId: active.jobId,
        chars: text.length,
        preview: text.slice(-TAIL),
        thinking,
        extras,
        stage,
      });
    };

    const finish = (cancelledByUpgrade) => {
      if (!active) return;
      const cur = active;
      active = null;
      if (cur.endTimer) clearTimeout(cur.endTimer);
      if (cur.pollTimer) clearInterval(cur.pollTimer);
      if (cancelledByUpgrade) {
        post({ type: 'end', jobId: cur.jobId, status: 'stopped', chars: 0, preview: '' });
      } else {
        const latest = readNewestChat();
        const isNewMsg = latest.idx > cur.baseIdx || (latest.idx === cur.baseIdx && latest.text !== cur.baseText);
        const text = isNewMsg ? latest.text : '';
        const status = cur.aborted ? 'stopped' : (isNewMsg && latest.hasError ? 'failed' : 'done');
        post({ type: 'end', jobId: cur.jobId, status, chars: text.length, preview: text.slice(-TAIL) });
      }
      keepAlive.update();
    };

    const check = () => {
      if (pageAnnounces() || hasActiveModelJob()) {
        if (active) finish(true);
        return;
      }
      const spinner = findSpinner();
      // A model job can finish while its cancel button still shows stage 4.
      // Re-arm only when that spinner disappears or a new one replaces it.
      if (ignoredSpinner) {
        if (spinner && ignoredSpinner.isConnected !== false) return;
        ignoredSpinner = null;
      }
      if (spinner) {
        if (!active) {
          const base = readNewestChat();
          const stage = stageOf(spinner);
          active = {
            jobId: 'dom:' + (++seq),
            baseIdx: base.idx,
            baseText: base.text,
            lastChars: -1,
            lastStage: stage,
            lastThinking: false,
            aborted: false,
            endTimer: null,
            pollTimer: setInterval(() => { check(); emitProgress(false); }, 1000),
          };
          post({ type: 'start', jobId: active.jobId, model: '', title: readCharacterTitle(), stage });
          sendPortrait(active.jobId, '');
          keepAlive.update();
        } else {
          if (active.endTimer) { clearTimeout(active.endTimer); active.endTimer = null; }
          emitProgress(false);
        }
      } else if (active && !active.endTimer) {
        active.endTimer = setTimeout(() => finish(false), 1500);
      }
    };

    document.addEventListener('click', (event) => {
      if (!active) return;
      const btn = event.target && event.target.closest ? event.target.closest('button[aria-labelledby="cancel"]') : null;
      if (btn) active.aborted = true;
    }, true);

    const startObserving = () => {
      if (!document.body) return;
      let scheduled = false;
      const mo = new MutationObserver(() => {
        if (pageAnnounces() || scheduled) return;
        scheduled = true;
        setTimeout(() => { scheduled = false; check(); }, 150);
      });
      mo.observe(document.body, { childList: true, subtree: true, attributes: true, attributeFilter: ['class'] });
    };
    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', startObserving, { once: true });
    } else {
      startObserving();
    }

    return {
      isActive: () => active !== null,
      currentStage,
      yieldToModelJob: () => { if (active) finish(true); },
      ignoreCurrentSpinner: () => { ignoredSpinner = findSpinner(); },
      stop: (jobId) => {
        if (!active || active.jobId !== jobId) return;
        active.aborted = true;
        const btn = document.querySelector('button[aria-labelledby="cancel"]');
        if (btn) btn.click();
      },
    };
  })();

  // ---- native → page commands (Live Activity stop button, chat deep-link) ----
  window.__pocketRisuStopGeneration = (jobId) => {
    if (typeof jobId !== 'string' || !jobId) return;
    if (jobId.startsWith('chat:')) {
      window.dispatchEvent(new CustomEvent('pocketrisu:stop', { detail: { id: jobId.slice(5) } }));
    } else if (jobId.startsWith('dom:')) {
      domWatch.stop(jobId);
    } else {
      const job = jobs.get(jobId);
      if (!job || job.ended) return;
      window.fetch(location.origin + '/api/model-jobs/' + encodeURIComponent(jobId), {
        method: 'DELETE', redirect: 'error',
        headers: job.auth ? { 'risu-auth': job.auth } : undefined,
      }).catch(() => {});
    }
  };
  window.__pocketRisuOpenChat = (jobId) => {
    if (typeof jobId !== 'string' || !jobId) return;
    if (jobId.startsWith('chat:')) {
      window.dispatchEvent(new CustomEvent('pocketrisu:open-chat', { detail: { id: jobId.slice(5) } }));
    }
  };
})();
"""#
}
