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
  const listeners = new Map()
  const listen = (name, fn) => listeners.set(name, fn)
  const document = {
    body: {}, addEventListener: listen,
    removeEventListener(name, fn) { if (listeners.get(name) === fn) listeners.delete(name) },
    createElement: () => ({
      getContext: () => ({ drawImage() {} }),
      toDataURL: () => 'data:image/jpeg;base64,TEST',
    }),
    querySelector: s => spinner && s.includes('cancel') ? { className: 'chat-process-stage-' + spinner } : null,
    querySelectorAll: () => [],
  }
  const window = {
    addEventListener: listen,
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
    getComputedStyle: icon => ({ backgroundImage: 'url("' + icon.url + '")' }),
    Image: class { naturalWidth = 64; naturalHeight = 48; async decode() {} },
    HTMLAnchorElement: class {}, MutationObserver: class { constructor(fn) { mutation = fn } observe() {} },
    setTimeout: timer, setInterval: interval, clearInterval, clearTimeout,
  })
  return {
    window, document, events, requests, fetch: window.fetch,
    event(name, event) { listeners.get(name)?.(event) },
    generation(detail) { this.event('pocketrisu:generation', { detail: { id: 'a', title: '여울', ...detail } }) }, stop: window.__pocketRisuStopGeneration,
    render(visible, stage = 3) { spinner = visible ? stage : 0; mutation() },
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

function avatarRow(url, { role = 'char', name = '여울', body = false } = {}) {
  return {
    dataset: { role },
    querySelector(selector) {
      if (selector.includes('data-character-avatar')) return { url, closest: () => body, getClientRects: () => [1] }
      if (selector.includes('chat-width')) return { textContent: name }
      return null
    },
  }
}

for (const [platform, source] of Object.entries(scripts)) {
  test(platform + ' · 같은 캐릭터의 프로필만 한 번 전달하고 다른 사람과 본문 이미지는 제외', async t => {
    const h = page(t, source)
    h.window.__risuAvatar = true
    h.document.querySelectorAll = () => [
      avatarRow('/avatar'), avatarRow('/avatar'), avatarRow('/user', {role: 'user'}),
      avatarRow('/image', {body: true}), avatarRow('/other', {name: '민수'}),
      avatarRow('https://external.invalid/photo'),
    ]
    h.generation({type: 'start'})
    await wait(5)
    assert.equal(h.events.length, 2)
    assert.equal(h.events[1].type, 'avatar')
    assert.equal(h.events[1].jobId, 'chat:a')
    assert.equal(h.events[1].jpeg, 'TEST')
  })

  test(platform + ' · 프로필이 불분명하거나 작업이 이미 끝났으면 아바타를 전송하지 않음', async t => {
    const h = page(t, source)
    h.window.__risuAvatar = true
    h.document.querySelectorAll = () => [avatarRow('/a'), avatarRow('/b')]
    h.generation({type: 'start'})
    await wait(5)
    h.document.querySelectorAll = () => [avatarRow('/b')]
    h.generation({type: 'start', id: 'b'})
    h.generation({type: 'end', id: 'b', status: 'done'})
    await wait(5)
    assert.ok(!h.events.some(e => e.type === 'avatar'))
  })

  test(platform + ' · 상태만 표시할 때 진행·완료 본문과 디코딩 중인 아바타를 전달하지 않음', async t => {
    const h = page(t, source)
    h.document.querySelectorAll = () => [avatarRow('/avatar')]
    h.window.__risuAvatar = true
    h.generation({type: 'start'})
    h.window.__risuAvatar = false
    h.window.__risuPreview = false
    await wait(5)
    h.generation({type: 'progress', preview: '비밀', stage: 3, chars: 2})
    h.generation({type: 'end', preview: '비밀', status: 'done', chars: 2})
    assert.deepEqual(h.events.map(e => e.type), ['start', 'progress', 'end'])
    assert.equal(h.events[1].stage, 3)
    assert.equal(h.events[2].chars, 2)
    assert.ok(!JSON.stringify(h.events).includes('비밀'))
  })
}

test('iOS · 채팅 이미지 길게 누르기만 저장 메뉴를 열고 스크롤, 링크, 짧은 탭은 무시', async t => {
  const h = page(t, scripts.iOS)
  const img = { matches: () => true, closest: () => null, naturalWidth: 48, isConnected: true, src: 'blob:https://mock.invalid/img' }
  const start = target => h.event('touchstart', { target, isTrusted: true, touches: [{clientX: 1, clientY: 1}] })
  start(img)
  h.event('touchmove', {touches: [{clientX: 1, clientY: 30}]})
  await wait(600)
  assert.equal(h.events.length, 0)
  h.event('touchend')
  start(img)
  h.event('touchend')
  start({...img, closest: () => ({})})
  await wait(600)
  assert.equal(h.events.length, 0)
  start(img)
  await wait(600)
  assert.equal(h.events[0]?.type, 'save-image')
  assert.equal(h.requests.length, 0)
  assert.equal(await h.window.__risuReadImage('wrong'), null)
  assert.equal(h.requests.length, 0)
})

for (const [platform, source] of Object.entries(scripts)) {
  test(platform + ' · 별도 서버 이벤트 없이 생성 스피너와 캐릭터 재생성 버튼으로 프로필 감지', async t => {
    const h = page(t, source)
    h.window.__risuAvatar = true
    const character = avatarRow('/portrait')
    character.dataset = { chatIndex: '8' }
    character.getAttribute = () => '8'
    const lookup = character.querySelector
    character.querySelector = s => s.includes('button-icon-reroll') ? {} : lookup(s)
    h.document.querySelectorAll = () => [character]
    h.render(true)
    await wait(250)
    assert.match(h.events[0].jobId, /^dom:/)
    assert.equal(h.events[1].type, 'avatar')
    assert.equal(h.events[1].jobId, h.events[0].jobId)
  })

  test(platform + ' · 완료 대기 중 스피너가 사라져도 후처리 단계를 유지', async t => {
    const h = page(t, source)
    h.render(true, 4)
    await wait(250)
    h.render(false)
    await wait(1200)
    assert.equal(h.events.at(-1).type, 'progress')
    assert.equal(h.events.at(-1).stage, 4)
    assert.equal(h.events.at(-1).extras, true)
  })
}
