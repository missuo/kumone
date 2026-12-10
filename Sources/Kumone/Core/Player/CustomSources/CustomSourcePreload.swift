import Foundation

/// The JavaScript run in a custom source's context before the script
/// itself. It builds the `lx` object LX Music exposes to custom sources
/// (desktop `src/main/modules/userApi/renderer/preload.js`, mobile
/// `user-api-preload.js`) on top of a handful of native functions, then
/// returns the hooks the host calls back into.
///
/// It is a function expression taking `(native, scriptInfo)`; the native
/// bridge is never reachable from the script's global scope.
enum CustomSourcePreload {
    static let source = #"""
(function (native, scriptInfo) {
  'use strict'
  const G = globalThis

  const errorMessage = (err) => {
    if (err == null) return 'Unknown error'
    if (typeof err === 'string') return err
    if (typeof err.message === 'string') return err.message
    try { return String(err) } catch (_) { return 'Unknown error' }
  }
  const reportError = (err) => { native.reportError(errorMessage(err)) }

  // MARK: console

  const format = (value) => {
    if (typeof value === 'string') return value
    if (value instanceof Error) return (value.stack ? value.message + '\n' + value.stack : value.message)
    try {
      const json = JSON.stringify(value)
      return json === undefined ? String(value) : json
    } catch (_) {
      return String(value)
    }
  }
  const makeLogger = (level) => (...args) => { native.log(level, args.map(format).join(' ')) }
  G.console = {
    log: makeLogger('log'),
    info: makeLogger('info'),
    debug: makeLogger('debug'),
    trace: makeLogger('debug'),
    warn: makeLogger('warn'),
    error: makeLogger('error'),
    group: makeLogger('log'),
    groupEnd: () => {},
    time: () => {},
    timeEnd: () => {},
  }

  // MARK: timers

  const timers = new Map()
  let timerSeq = 0
  const MAX_TIMERS = 1000
  const addTimer = (callback, delay, args, repeat) => {
    if (typeof callback !== 'function') throw new TypeError('callback must be a function')
    if (timers.size >= MAX_TIMERS) throw new Error('Too many timers')
    const id = ++timerSeq
    let ms = Number(delay)
    if (!Number.isFinite(ms) || ms < 0) ms = 0
    if (repeat) ms = Math.max(ms, 10)
    timers.set(id, { callback, args, repeat: repeat ? ms : 0 })
    native.setTimer(id, ms)
    return id
  }
  const fireTimer = (id) => {
    const timer = timers.get(id)
    if (!timer) return
    if (!timer.repeat) timers.delete(id)
    try {
      timer.callback.apply(G, timer.args)
    } catch (err) {
      reportError(err)
    }
    if (timer.repeat && timers.has(id)) native.setTimer(id, timer.repeat)
  }
  const clearTimer = (id) => { timers.delete(id) }
  G.setTimeout = (callback, delay, ...args) => addTimer(callback, delay, args, false)
  G.setInterval = (callback, delay, ...args) => addTimer(callback, delay, args, true)
  G.clearTimeout = clearTimer
  G.clearInterval = clearTimer
  if (typeof G.queueMicrotask !== 'function') {
    G.queueMicrotask = (callback) => { Promise.resolve().then(callback).catch(reportError) }
  }

  // MARK: bytes

  const bareU8 = (u8) => (u8.byteOffset === 0 && u8.byteLength === u8.buffer.byteLength) ? u8 : u8.slice()
  const toU8 = (input) => {
    if (input instanceof Uint8Array) return bareU8(input)
    if (ArrayBuffer.isView(input)) return bareU8(new Uint8Array(input.buffer, input.byteOffset, input.byteLength))
    if (input instanceof ArrayBuffer) return new Uint8Array(input)
    if (Array.isArray(input)) return Uint8Array.from(input)
    if (input && input.type === 'Buffer' && Array.isArray(input.data)) return Uint8Array.from(input.data)
    if (typeof input === 'string') return native.utf8Encode(input)
    throw new TypeError('Unsupported buffer input: ' + typeof input)
  }

  /// Node's Buffer as far as custom sources use it: a Uint8Array whose
  /// toString takes an encoding.
  class LxBuffer extends Uint8Array {
    toString(encoding) { return bufToString(this, encoding) }
    toJSON() { return { type: 'Buffer', data: Array.from(this) } }
    equals(other) {
      const b = toU8(other)
      if (b.length !== this.length) return false
      for (let i = 0; i < b.length; i++) if (b[i] !== this[i]) return false
      return true
    }
  }
  const asBuffer = (u8) => {
    if (u8 instanceof LxBuffer) return u8
    Object.setPrototypeOf(u8, LxBuffer.prototype)
    return u8
  }
  const latin1Encode = (str) => {
    const out = new Uint8Array(str.length)
    for (let i = 0; i < str.length; i++) out[i] = str.charCodeAt(i) & 0xff
    return out
  }
  const latin1Decode = (u8) => {
    let out = ''
    for (let i = 0; i < u8.length; i += 0x8000) {
      out += String.fromCharCode.apply(null, u8.subarray(i, i + 0x8000))
    }
    return out
  }
  const hexEncode = (u8) => {
    let out = ''
    for (let i = 0; i < u8.length; i++) out += (u8[i] < 16 ? '0' : '') + u8[i].toString(16)
    return out
  }
  const hexDecode = (str) => {
    const clean = str.length % 2 ? str.slice(0, -1) : str
    const out = new Uint8Array(clean.length / 2)
    for (let i = 0; i < out.length; i++) {
      const byte = parseInt(clean.substr(i * 2, 2), 16)
      if (Number.isNaN(byte)) return out.slice(0, i)
      out[i] = byte
    }
    return out
  }
  const normalizeEncoding = (encoding) => String(encoding || 'utf8').toLowerCase().replace('-', '')
  function bufToString(buf, encoding) {
    const u8 = toU8(buf)
    switch (normalizeEncoding(encoding)) {
      case 'hex': return hexEncode(u8)
      case 'base64': return native.base64Encode(u8)
      case 'base64url': return native.base64Encode(u8).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
      case 'binary':
      case 'latin1': return latin1Decode(u8)
      case 'ascii': return latin1Decode(u8.map((b) => b & 0x7f))
      default: return native.utf8Decode(u8)
    }
  }
  function bufferFrom(input, encoding) {
    if (typeof input === 'string') {
      switch (normalizeEncoding(encoding)) {
        case 'hex': return asBuffer(hexDecode(input))
        case 'base64':
        case 'base64url': return asBuffer(native.base64Decode(input))
        case 'binary':
        case 'latin1':
        case 'ascii': return asBuffer(latin1Encode(input))
        default: return asBuffer(native.utf8Encode(input))
      }
    }
    return asBuffer(toU8(input).slice())
  }

  G.btoa = (str) => native.base64Encode(latin1Encode(String(str)))
  G.atob = (str) => latin1Decode(native.base64Decode(String(str)))
  if (typeof G.TextEncoder !== 'function') {
    G.TextEncoder = class TextEncoder {
      get encoding() { return 'utf-8' }
      encode(str) { return native.utf8Encode(String(str === undefined ? '' : str)) }
    }
  }
  if (typeof G.TextDecoder !== 'function') {
    G.TextDecoder = class TextDecoder {
      get encoding() { return 'utf-8' }
      decode(buf) { return buf === undefined ? '' : native.utf8Decode(toU8(buf)) }
    }
  }

  // MARK: lx.utils

  const utils = {
    crypto: {
      aesEncrypt(buffer, mode, key, iv) {
        return asBuffer(native.aesEncrypt(toU8(buffer), String(mode), toU8(key), iv == null || iv === '' ? new Uint8Array(0) : toU8(iv)))
      },
      rsaEncrypt(buffer, key) {
        if (typeof key !== 'string') throw new Error('Invalid RSA key')
        return asBuffer(native.rsaEncrypt(toU8(buffer), key))
      },
      randomBytes(size) {
        return asBuffer(native.randomBytes(Number(size) || 0))
      },
      md5(str) {
        return native.md5(toU8(str))
      },
    },
    buffer: {
      from: bufferFrom,
      bufToString,
    },
    zlib: {
      inflate(buf) {
        return new Promise((resolve, reject) => {
          try { resolve(asBuffer(native.inflate(toU8(buf)))) } catch (err) { reject(new Error(errorMessage(err))) }
        })
      },
      deflate(data) {
        return new Promise((resolve, reject) => {
          try { resolve(asBuffer(native.deflate(toU8(data)))) } catch (err) { reject(new Error(errorMessage(err))) }
        })
      },
    },
  }

  // MARK: lx.request

  const pendingRequests = new Map()
  let requestSeq = 0
  const headerValue = (headers, name) => {
    const lower = name.toLowerCase()
    for (const key of Object.keys(headers)) if (key.toLowerCase() === lower) return headers[key]
    return undefined
  }
  const urlEncode = (object) => Object.keys(object)
    .map((key) => encodeURIComponent(key) + '=' + encodeURIComponent(object[key] == null ? '' : object[key]))
    .join('&')
  const encodeMultipart = (object, headers) => {
    const boundary = '----KumoneFormBoundary' + Math.random().toString(16).slice(2)
    let body = ''
    for (const key of Object.keys(object)) {
      body += '--' + boundary + '\r\n'
      body += 'Content-Disposition: form-data; name="' + String(key).replace(/"/g, '%22') + '"\r\n\r\n'
      body += String(object[key] == null ? '' : object[key]) + '\r\n'
    }
    body += '--' + boundary + '--\r\n'
    headers['Content-Type'] = 'multipart/form-data; boundary=' + boundary
    return native.utf8Encode(body)
  }

  const request = (url, options, callback) => {
    if (typeof options === 'function') { callback = options; options = {} }
    options = options || {}
    if (typeof callback !== 'function') callback = () => {}
    const headers = {}
    if (options.headers && typeof options.headers === 'object') {
      for (const key of Object.keys(options.headers)) {
        const value = options.headers[key]
        if (value != null) headers[key] = String(value)
      }
    }
    let body = null
    if (options.body != null) {
      const raw = options.body
      if (typeof raw === 'string') {
        body = native.utf8Encode(raw)
      } else if (raw instanceof ArrayBuffer || ArrayBuffer.isView(raw)) {
        body = toU8(raw)
      } else if (typeof raw === 'object') {
        const type = String(headerValue(headers, 'content-type') || '')
        if (/x-www-form-urlencoded/i.test(type)) {
          body = native.utf8Encode(urlEncode(raw))
        } else {
          if (!type) headers['Content-Type'] = 'application/json'
          body = native.utf8Encode(JSON.stringify(raw))
        }
      } else {
        body = native.utf8Encode(String(raw))
      }
    } else if (options.form && typeof options.form === 'object') {
      if (!headerValue(headers, 'content-type')) headers['Content-Type'] = 'application/x-www-form-urlencoded'
      body = native.utf8Encode(urlEncode(options.form))
    } else if (options.formData && typeof options.formData === 'object') {
      body = encodeMultipart(options.formData, headers)
    }
    const id = ++requestSeq
    pendingRequests.set(id, callback)
    native.request(id, String(url), JSON.stringify({
      method: String(options.method || 'get').toUpperCase(),
      headers,
      timeout: typeof options.timeout === 'number' && options.timeout > 0 ? options.timeout : 0,
      binary: options.binary === true,
    }), body)
    return () => {
      if (pendingRequests.delete(id)) native.abortRequest(id)
    }
  }

  const httpResponse = (id, error, statusCode, statusMessage, headers, raw, binary) => {
    const callback = pendingRequests.get(id)
    if (!callback) return
    pendingRequests.delete(id)
    try {
      if (error != null) {
        callback.call(lx, new Error(error), null, null)
        return
      }
      const rawBuffer = asBuffer(raw)
      let body
      if (binary) {
        body = rawBuffer
      } else {
        body = native.utf8Decode(rawBuffer)
        try { body = JSON.parse(body) } catch (_) {}
      }
      callback.call(lx, null, {
        statusCode,
        statusMessage,
        headers,
        bytes: rawBuffer.length,
        raw: rawBuffer,
        body,
      }, body)
    } catch (err) {
      reportError(err)
    }
  }

  // MARK: events

  const EVENT_NAMES = {
    request: 'request',
    inited: 'inited',
    updateAlert: 'updateAlert',
  }
  const eventNames = Object.values(EVENT_NAMES)
  const allSources = ['kw', 'kg', 'tx', 'wy', 'mg', 'local']
  const supportQualitys = {
    kw: ['128k', '320k', 'flac', 'flac24bit'],
    kg: ['128k', '320k', 'flac', 'flac24bit'],
    tx: ['128k', '320k', 'flac', 'flac24bit'],
    wy: ['128k', '320k', 'flac', 'flac24bit'],
    mg: ['128k', '320k', 'flac', 'flac24bit'],
    local: [],
  }
  const supportActions = {
    kw: ['musicUrl'],
    kg: ['musicUrl'],
    tx: ['musicUrl'],
    wy: ['musicUrl'],
    mg: ['musicUrl'],
    xm: ['musicUrl'],
    local: ['musicUrl', 'lyric', 'pic'],
  }
  let requestHandler = null
  let isInited = false
  let isShowedUpdateAlert = false

  const handleInit = (info) => {
    if (!info) throw new Error('Missing required parameter init info')
    const sources = {}
    for (const source of allSources) {
      const userSource = info.sources[source]
      if (!userSource || userSource.type !== 'music') continue
      sources[source] = {
        type: 'music',
        actions: supportActions[source].filter((a) => userSource.actions.includes(a)),
        qualitys: supportQualitys[source].filter((q) => userSource.qualitys.includes(q)),
      }
    }
    native.inited(JSON.stringify({ sources }))
  }

  const lx = {
    EVENT_NAMES,
    request,
    send(eventName, data) {
      return new Promise((resolve, reject) => {
        if (!eventNames.includes(eventName)) return reject(new Error('The event is not supported: ' + eventName))
        switch (eventName) {
          case EVENT_NAMES.inited:
            if (isInited) return reject(new Error('Script is inited'))
            isInited = true
            try {
              handleInit(data)
            } catch (err) {
              native.initFailed(errorMessage(err))
              return reject(err)
            }
            resolve()
            break
          case EVENT_NAMES.updateAlert:
            if (isShowedUpdateAlert) return reject(new Error('The update alert can only be called once.'))
            if (!data || typeof data !== 'object') return reject(new Error('parameter format error.'))
            if (!data.log || typeof data.log !== 'string') return reject(new Error('log is required.'))
            isShowedUpdateAlert = true
            native.updateAlert(data.log.length > 1024 ? data.log.substring(0, 1024) + '...' : data.log,
              typeof data.updateUrl === 'string' && /^https?:\/\//.test(data.updateUrl) && data.updateUrl.length <= 1024 ? data.updateUrl : null)
            resolve()
            break
          default:
            reject(new Error('Unknown event name: ' + eventName))
        }
      })
    },
    on(eventName, handler) {
      if (eventName !== EVENT_NAMES.request) return Promise.reject(new Error('The event is not supported: ' + eventName))
      requestHandler = handler
      return Promise.resolve()
    },
    utils,
    currentScriptInfo: scriptInfo,
    version: '2.0.0',
    env: 'desktop',
  }

  const deepFreeze = (object) => {
    if (object == null || (typeof object !== 'object' && typeof object !== 'function')) return
    if (Object.isFrozen(object)) return
    Object.freeze(object)
    for (const key of Object.getOwnPropertyNames(object)) {
      try { deepFreeze(object[key]) } catch (_) {}
    }
  }
  deepFreeze(lx)
  Object.defineProperty(G, 'lx', { value: lx, writable: false, configurable: false, enumerable: true })
  G.window = G
  G.self = G

  // MARK: hooks for the host

  const dispatch = (callID, payload) => {
    let data
    try {
      data = JSON.parse(payload)
    } catch (err) {
      native.respond(callID, false, 'Invalid request')
      return
    }
    if (typeof requestHandler !== 'function') {
      native.respond(callID, false, 'Request event is not defined')
      return
    }
    try {
      Promise.resolve(requestHandler.call(lx, { source: data.source, action: data.action, info: data.info }))
        .then((response) => {
          if (data.action !== 'musicUrl') throw new Error('Unsupported action: ' + data.action)
          if (typeof response !== 'string' || response.length > 2048 || !/^https?:/.test(response)) throw new Error('failed')
          native.respond(callID, true, response)
        })
        .catch((err) => { native.respond(callID, false, errorMessage(err)) })
    } catch (err) {
      native.respond(callID, false, errorMessage(err))
    }
  }

  return { dispatch, httpResponse, fireTimer, reportError }
})
"""#
}
