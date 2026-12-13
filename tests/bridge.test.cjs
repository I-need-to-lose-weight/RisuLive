// RisuLive 저장소 루트에서 Node 22 이상으로 실행
// node --test tests/bridge.test.cjs
// 네트워크 없이 두 앱의 실제 브리지 소스를 읽어 모의 응답과 DOM으로 검사합니다.
const { test } = require('node:test')
const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const vm = require('node:vm')
const { setTimeout: wait } = require('node:timers/promises')

const scripts = {
  Android: readFileSync('android/app/src/main/assets/bridge.js', 'utf8'),
  iOS: readFileSync('ios/App/BridgeScript.swift', 'utf8').split('#"""')[1].split('"""#')[0],
}
const base = '/api/model-jobs'
const path = base + '/abc'
const start = { method: 'POST', body: JSON.stringify({ kind: 'main' }) }

function page(t, source, status = 200) {
  const events = []
  const requests = []
  const timers = new Set()
  let mutation, spinner = false
  const timer = (fn, ms, ...args) => {
    const id = setTimeout(fn, ms, ...args)
    timers.add(id)
    return id
  }
  const interval = (fn, ms, ...args) => {
    const id = setInterval(fn, ms, ...args)
    timers.add(id)
    return id
  }
  t.after(() => { for (const id of timers) clearTimeout(id) })
  const document = {
    body: {}, addEventListener() {},
    querySelector: s => spinner && s.includes('cancel') ? { className: 'chat-process-stage-3' } : null,
    querySelectorAll: () => [],
  }
  const window = {
    addEventListener() {},
    pocketrisu: { postMessage: s => events.push(JSON.parse(s)) },
    webkit: { messageHandlers: { pocketrisu: { postMessage: msg => events.push(msg) } } },
    fetch: async (url, options = {}) => {
      requests.push({ url, options })
      if (url.endsWith('/claim') || options.method === 'DELETE') {
        const code = Array.isArray(status) ? status.shift() : status
        if (!code) throw new TypeError('offline')
        return Response.json({}, { status: code })
      }
      if (url === path) return Response.json({ status: 'failed' })
      if (url.endsWith('/stream')) return new Response('data: {"choices":[{"delta":{"content":"hello"}}]}\n\n')
      if (url === base && options.method === 'POST') {
        const response = Response.json({ jobId: 'abc' })
        // 웹앱이 먼저 작업 ID를 읽고 브리지는 복제본을 나중에 읽는 순서
        response.clone = () => ({ json: async () => { await wait(30); return { jobId: 'abc' } } })
        return response
      }
      return Response.json({ status: 'running', jobs: [{ kind: 'main', id: 'abc', status: 'running' }] })
    },
  }
  vm.runInNewContext(source, {
    window, document, location: new URL('https://mock.invalid'), URL, TextDecoder, Headers,
    HTMLAnchorElement: class {}, MutationObserver: class { constructor(fn) { mutation = fn } observe() {} },
    setTimeout: timer, setInterval: interval, clearInterval, clearTimeout,
  })
  return {
    events, requests, fetch: window.fetch, stop: window.__pocketRisuStopGeneration,
    render(visible) { spinner = visible; mutation() },
  }
}

for (const [platform, source] of Object.entries(scripts)) {
  test(platform + ' · 등록 완료 후 정상 스트림은 5글자와 완료 이벤트를 전달', async t => {
    const h = page(t, source)
    await (await h.fetch(base, start)).json()
    await wait(100)
    await (await h.fetch(path + '/stream')).text()
    await wait(100)
    await h.fetch(path + '/claim', { method: 'POST' })
    await wait(100)
    const end = h.events.filter(e => e.type === 'end')
    assert.equal(end.length, 1)
    assert.equal(end[0].status, 'done')
    assert.equal(end[0].chars, 5)
    assert.equal(end[0].preview, 'hello')
  })
  for (const action of ['DELETE', 'claim']) {
    test(platform + ' · ' + action + ' 실패 후 서버가 running이면 종료하지 않음', async t => {
      const h = page(t, source, 503)
      await h.fetch(base + '?active=1')
      await wait(50)
      assert.equal(h.events[0]?.type, 'start')
      if (action === 'DELETE') h.stop('abc')
      else await h.fetch(path + '/claim', { method: 'POST' })
      await wait(30)
      await h.fetch(base + '?active=1')
      await wait(50)
      assert.deepEqual(h.events.filter(e => e.type === 'end').map(e => e.status), [])
    })
  }
  test(platform + ' · 작업 등록 직후 열린 스트림에서도 5글자 감지', async t => {
    const h = page(t, source)
    const { jobId } = await (await h.fetch(base, start)).json()
    const res = await h.fetch(base + '/' + jobId + '/stream')
    assert.match(await res.text(), /hello/)
    await wait(150)
    assert.equal(h.events.findLast(e => e.type === 'progress')?.chars, 5)
  })
  test(platform + ' · 알림 중지 요청은 해당 작업의 인증을 사용하고 통신 실패 후 재시도 가능', async t => {
    const h = page(t, source, [0, 200])
    await h.fetch(base, { ...start, headers: { 'Risu-Auth': 'mock-auth' } })
    h.stop('abc')
    await wait(10)
    assert.equal(h.events.at(-1).type, 'start')
    h.stop('abc')
    await wait(10)
    assert.equal(h.events.at(-1).status, 'stopped')
    h.stop('abc')
    const stops = h.requests.filter(r => r.options.method === 'DELETE')
    assert.equal(stops.length, 2)
    assert.equal(stops[0].url, 'https://mock.invalid' + path)
    assert.equal(stops[0].options.headers['risu-auth'], 'mock-auth')
    assert.equal(stops[0].options.redirect, 'error')
    assert.ok(!JSON.stringify(h.events).includes('mock-auth'))
  })
  test(platform + ' · 서버가 실패를 확정한 작업은 claim 오류에도 실패로 종료', async t => {
    const h = page(t, source, 503)
    await h.fetch(base, start)
    await h.fetch(path)
    await h.fetch(path + '/claim', { method: 'POST' })
    await wait(10)
    assert.equal(h.events.at(-1).status, 'failed')
  })
  test(platform + ' · 후처리 스피너가 늦게 사라져도 완료는 한 번만 전송', async t => {
    const h = page(t, source)
    h.render(true)
    await wait(250)
    await h.fetch(base + '?active=1')
    await wait(70)
    assert.ok(h.events.some(e => e.type === 'start' && e.jobId === 'abc'))
    await h.fetch(path + '/claim', { method: 'POST' })
    await wait(50)
    h.render(true)
    await wait(250)
    h.render(false)
    await wait(1900)
    assert.deepEqual(h.events.filter(e => e.type === 'end' && e.status === 'done').map(e => e.jobId), ['abc'])
    h.render(true)
    await wait(250)
    assert.equal(h.events.at(-1).type, 'start')
    assert.match(h.events.at(-1).jobId, /^dom:/)
  })
}
