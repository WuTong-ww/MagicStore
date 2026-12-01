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

  globalThis.MagicStoreDialogue = Object.freeze({ request });
})();
