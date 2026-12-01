const assert = require('node:assert/strict');
const fs = require('node:fs');
const { createServer } = require('node:http');
const { test } = require('node:test');
const vm = require('node:vm');

const path = require('node:path').resolve(__dirname, '../../web/modelscope-dialogue.js');
const session = '0123456789abcdef0123456789abcdef';

test('the ModelScope bridge offers a native followup input for Web keyboard and IME', () => {
  const context = vm.createContext({});
  vm.runInContext(fs.readFileSync(path, 'utf8'), context);
  assert.equal(typeof context.MagicStoreDialogue.createFollowupInput, 'function');
});

test('the native followup input shares the canvas coordinates when the phone is rotated', () => {
  const makeElement = () => ({
    style: {}, children: [], append(child) { this.children.push(child); },
    addEventListener() {}, setAttribute() {},
  });
  const stage = makeElement();
  const document = { body: makeElement(), createElement: makeElement };
  const canvas = {
    parentElement: stage, clientWidth: 844, clientHeight: 390, offsetLeft: 0, offsetTop: 0,
    getBoundingClientRect: () => ({ left: 0, top: 0, width: 390, height: 844 }),
  };
  document.getElementById = () => canvas;
  const context = vm.createContext({ document });
  vm.runInContext(fs.readFileSync(path, 'utf8'), context);
  const field = context.MagicStoreDialogue.createFollowupInput('追问', 80, '', () => {});
  field.update(0.25, 0.25, 0.5, 0.125, 0.25, 0.25, 0.5, 0.125, 19, true);
  const [frame] = stage.children;
  assert.ok(frame, 'the input must rotate inside the same stage');
  assert.equal(frame.style.position, 'absolute');
  assert.equal(frame.style.left, '211px');
  assert.equal(frame.style.top, '97.5px');
  assert.equal(frame.style.width, '422px');
  assert.equal(frame.children[0].style.height, '48.75px');
});

test('the browser transport probes and posts to its own origin without redirects or credentials', async (t) => {
  const received = [];
  const status = '{"configured":true,"missing":[],"upstream":"ok"}';
  const server = createServer(async (request, response) => {
    let body = '';
    for await (const chunk of request) body += chunk;
    received.push({ method: request.method, path: request.url, headers: request.headers, body });
    if (request.method === 'HEAD') {
      response.writeHead(405).end();
      return;
    }
    if (request.method === 'GET' && request.url === '/api/status') {
      response.writeHead(200, { 'Content-Type': 'application/json' }).end(status);
      return;
    }
    if (body === 'redirect') {
      response.writeHead(307, { Location: '/escaped' }).end();
      return;
    }
    response.writeHead(200, { 'X-Magic-Mode': 'online' }).end('{"reply_text":"慢慢说"}');
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise((resolve) => server.close(resolve)));

  const origin = `http://127.0.0.1:${server.address().port}`;
  const options = [];
  const context = vm.createContext({
    AbortController, TextDecoder, URL, setTimeout, clearTimeout,
    location: { origin, href: origin + '/embedded/play' },
    fetch: (url, init) => {
      options.push([init.mode, init.credentials, init.redirect, init.cache]);
      return fetch(url, init);
    },
  });
  vm.runInContext(fs.readFileSync(path, 'utf8'), context);
  const send = (method, body = '') => new Promise((resolve) => {
    context.MagicStoreDialogue.request(method, session, body, (...args) => resolve(args));
  });

  assert.equal((await fetch(origin + '/api/dialogue', { method: 'HEAD' })).status, 405);
  assert.deepEqual(await send('GET'), [200, '', status, '']);
  assert.deepEqual(await send('POST', '{"input_text":"你好"}'), [200, 'online', '{"reply_text":"慢慢说"}', '']);
  assert.deepEqual(await send('POST', 'redirect'), [0, '', '', 'UPSTREAM_INVALID_OR_UNAVAILABLE']);
  assert.deepEqual(received.map(({ method, path }) => [method, path]), [
    ['HEAD', '/api/dialogue'], ['GET', '/api/status'], ['POST', '/api/dialogue'], ['POST', '/api/dialogue'],
  ]);
  assert.equal(received[1].headers['x-magic-session-id'], undefined);
  assert.equal(received[1].body, '');
  assert.ok(received.slice(2).every(({ headers }) => headers['x-magic-session-id'] === session));
  assert.equal(received[2].headers['content-type'], 'application/json');
  assert.equal(received[2].headers.authorization, undefined);
  assert.equal(received[2].body, '{"input_text":"你好"}');
  assert.deepEqual(options, Array(3).fill(['same-origin', 'omit', 'error', 'no-store']));
});

test('the browser transport aborts on the shared deadline without retrying', async () => {
  let expire;
  let requests = 0;
  const context = vm.createContext({
    AbortController, TextDecoder, URL,
    location: { origin: 'https://example.invalid' },
    setTimeout: (callback, milliseconds) => {
      assert.equal(milliseconds, 8000);
      expire = callback;
      return 1;
    },
    clearTimeout: () => {},
    fetch: (_url, { signal }) => {
      requests++;
      return new Promise((_resolve, reject) => {
        signal.addEventListener('abort', () => reject(signal.reason));
      });
    },
  });
  vm.runInContext(fs.readFileSync(path, 'utf8'), context);
  const result = new Promise((resolve) => {
    context.MagicStoreDialogue.request('POST', session, '{}', (...args) => resolve(args));
  });
  expire();
  assert.deepEqual(await result, [0, '', '', 'UPSTREAM_TIMEOUT']);
  assert.equal(requests, 1);
});

test('canceling one browser request leaves another request active', async () => {
  const requests = [];
  const context = vm.createContext({
    AbortController, TextDecoder, URL, setTimeout, clearTimeout,
    location: { origin: 'https://example.invalid' },
    fetch: (_url, { signal }) => new Promise((resolve, reject) => {
      signal.addEventListener('abort', () => reject(signal.reason));
      requests.push({ resolve, signal });
    }),
  });
  vm.runInContext(fs.readFileSync(path, 'utf8'), context);
  function send(method) {
    let controller;
    const result = new Promise((resolve) => {
      controller = context.MagicStoreDialogue.request(method, session, '{}', (...args) => resolve(args));
    });
    return [controller, result];
  }

  const [post, posted] = send('POST');
  const [, probed] = send('GET');
  try {
    assert.equal(typeof post.abort, 'function');
    post.abort('CANCELLED');
    assert.deepEqual(await posted, [0, '', '', 'CANCELLED']);
    assert.equal(requests[1].signal.aborted, false);
  } finally {
    requests[0].resolve(new Response('{}'));
    requests[1].resolve(new Response('{"configured":true,"missing":[],"upstream":"not_checked"}'));
  }
  assert.deepEqual(await probed, [200, '', '{"configured":true,"missing":[],"upstream":"not_checked"}', '']);
});
