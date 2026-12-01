(() => {
  'use strict';

  const timeoutMs = 8000;
  const maxResponseBytes = 128 * 1024;

  async function readBody(response) {
    if (!response.body) return '';
    const reader = response.body.getReader();
    const decoder = new TextDecoder('utf-8', { fatal: true });
    let bytes = 0;
    let text = '';
    while (true) {
      const { done, value } = await reader.read();
      if (done) return text + decoder.decode();
      bytes += value.byteLength;
      if (bytes > maxResponseBytes) {
        await reader.cancel();
        throw new Error('Oversized dialogue response');
      }
      text += decoder.decode(value, { stream: true });
    }
  }

  function request(method, sessionId, body, complete) {
    const controller = new AbortController();
    send(method, sessionId, body, controller, complete);
    return controller;
  }

  async function send(method, sessionId, body, controller, complete) {
    const isPost = method === 'POST';
    const deadline = setTimeout(() => controller.abort(), timeoutMs);
    let result;
    try {
      const headers = isPost ? {
        'X-Magic-Session-ID': sessionId,
        'Content-Type': 'application/json',
      } : {};
      const endpoint = isPost ? '/api/dialogue' : '/api/status';
      const response = await fetch(new URL(endpoint, location.origin), {
        method: isPost ? 'POST' : 'GET',
        headers,
        body: isPost ? body : undefined,
        mode: 'same-origin',
        credentials: 'omit',
        redirect: 'error',
        cache: 'no-store',
        signal: controller.signal,
      });
      const text = await readBody(response);
      result = [response.status, response.headers.get('X-Magic-Mode') ?? '', text, ''];
    } catch {
      result = [0, '', '', 'UPSTREAM_INVALID_OR_UNAVAILABLE'];
    } finally {
      clearTimeout(deadline);
    }
    // Always finish on a later turn, even if fetch setup throws synchronously.
    await Promise.resolve();
    if (controller.signal.aborted) {
      const reason = controller.signal.reason === 'CANCELLED' ? 'CANCELLED' : 'UPSTREAM_TIMEOUT';
      result = [0, '', '', reason];
    }
    complete(...result);
  }

  function createFollowupInput(placeholder, maxChars, value, onEdit) {
    const canvas = document.getElementById('canvas');
    const stage = canvas?.parentElement;
    if (!stage) return null;

    const frame = document.createElement('div');
    frame.hidden = true;
    Object.assign(frame.style, { position: 'absolute', zIndex: '1', overflow: 'hidden' });
    const input = document.createElement('input');
    input.type = 'text';
    input.id = 'modelscope-followup-input';
    input.lang = 'zh-CN';
    input.inputMode = 'text';
    input.enterKeyHint = 'send';
    input.autocomplete = 'off';
    input.spellcheck = false;
    input.placeholder = placeholder;
    input.setAttribute('aria-label', placeholder);
    input.value = value;
    Object.assign(input.style, {
      position: 'absolute', boxSizing: 'border-box', margin: '0', padding: '0 0.45em',
      border: '1px solid #826746', borderRadius: '3px', background: '#fff8e8',
      color: '#382719', fontFamily: '"Microsoft YaHei","PingFang SC","Noto Sans CJK SC",sans-serif',
    });
    frame.append(input);
    stage.append(frame);

    let composing = false;
    function publish(submit) {
      const characters = Array.from(input.value);
      if (characters.length > maxChars) input.value = characters.slice(0, maxChars).join('');
      onEdit(input.value, submit);
    }
    input.addEventListener('compositionstart', () => { composing = true; });
    input.addEventListener('compositionend', () => {
      composing = false;
      publish(false);
    });
    input.addEventListener('input', (event) => {
      if (!composing && !event.isComposing) publish(false);
    });
    input.addEventListener('blur', () => {
      if (composing) {
        composing = false;
        publish(false);
      }
    });
    input.addEventListener('keydown', (event) => {
      if (event.key !== 'Enter' || composing || event.isComposing || event.keyCode === 229) return;
      event.preventDefault();
      publish(true);
    });

    return Object.freeze({
      update(left, top, width, height, clipLeft, clipTop, clipWidth, clipHeight, font, enabled) {
        const canvasWidth = canvas.clientWidth;
        const canvasHeight = canvas.clientHeight;
        if (clipWidth <= 0 || clipHeight <= 0 || canvasWidth <= 0 || canvasHeight <= 0) {
          frame.hidden = true;
          return;
        }
        Object.assign(frame.style, {
          left: (canvas.offsetLeft + clipLeft * canvasWidth) + 'px',
          top: (canvas.offsetTop + clipTop * canvasHeight) + 'px',
          width: (clipWidth * canvasWidth) + 'px',
          height: (clipHeight * canvasHeight) + 'px',
        });
        Object.assign(input.style, {
          left: ((left - clipLeft) * canvasWidth) + 'px',
          top: ((top - clipTop) * canvasHeight) + 'px',
          width: (width * canvasWidth) + 'px',
          height: (height * canvasHeight) + 'px',
          fontSize: Math.max(16, font) + 'px',
        });
        input.disabled = !enabled;
        frame.hidden = false;
      },
      hide() { frame.hidden = true; },
      close() { frame.remove(); },
    });
  }

  globalThis.MagicStoreDialogue = Object.freeze({ request, createFollowupInput });
})();
