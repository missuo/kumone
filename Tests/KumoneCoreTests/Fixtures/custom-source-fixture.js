/**
 * @name 测试音源
 * @description Kumone test fixture, no real audio
 * @version 1.2.3
 * @author Kumone Tests
 * @homepage https://example.invalid/kumone
 */
// A self-written stand-in for an LX Music custom source. Every URL it
// produces points at custom-source.test, which the tests answer from a
// URLProtocol stub.
const { EVENT_NAMES, request, on, send, utils } = globalThis.lx
const API = 'https://custom-source.test'

const httpRequest = (url, options) => new Promise((resolve, reject) => {
  request(url, options, (err, resp) => {
    if (err) return reject(err)
    if (resp.statusCode !== 200) return reject(new Error('HTTP ' + resp.statusCode))
    resolve(resp.body)
  })
})

const handlers = {
  wy(musicInfo, type) {
    const id = String(musicInfo.songmid)
    return httpRequest(`${API}/wy?id=${id}&quality=${type}&interval=${musicInfo.interval}`, {
      method: 'get',
      headers: { 'X-Sign': utils.crypto.md5(id) },
    }).then(body => body.url)
  },
  kw(musicInfo, type) {
    return httpRequest(`${API}/kw`, {
      method: 'post',
      form: { rid: musicInfo.songmid, quality: type },
    }).then(body => body.data.url)
  },
}

const utilsReport = () => {
  const text = utils.buffer.from('Kumone 云', 'utf8')
  const aes = utils.crypto.aesEncrypt(utils.buffer.from('hello'), 'aes-128-ecb', utils.buffer.from('0123456789abcdef'), '')
  const parts = [
    utils.buffer.bufToString(text, 'hex'),
    text.toString('base64'),
    utils.buffer.from('S3Vtb25l', 'base64').toString(),
    utils.crypto.md5('kumone'),
    utils.buffer.bufToString(aes, 'hex'),
    String(utils.crypto.randomBytes(16).length),
    lx.currentScriptInfo.name,
    lx.version,
    lx.env,
  ]
  return utils.zlib.deflate(utils.buffer.from('zlib payload'))
    .then(compressed => utils.zlib.inflate(compressed))
    .then(inflated => parts.concat(inflated.toString()).map(encodeURIComponent).join('&'))
}

on(EVENT_NAMES.request, ({ source, action, info }) => {
  if (action !== 'musicUrl') return Promise.reject(new Error('action not supported'))
  const { musicInfo, type } = info
  switch (musicInfo.name) {
    case 'reject':
      return Promise.reject(new Error('no copyright'))
    case 'throw':
      throw new Error('handler threw')
    case 'hang':
      return new Promise(() => {})
    case 'invalid':
      return Promise.resolve('file:///etc/hosts')
    case 'timer':
      return new Promise(resolve => setTimeout(() => resolve(`${API}/timer.mp3`), 20))
    case 'busy': {
      const end = Date.now() + 4000
      while (Date.now() < end) {}
      return Promise.resolve(`${API}/late.mp3`)
    }
    case 'utils':
      return utilsReport().then(report => `${API}/utils?${report}`)
  }
  const handler = handlers[source]
  if (!handler) return Promise.reject(new Error('source not supported'))
  return handler(musicInfo, type)
})

console.log('fixture loaded', { version: lx.currentScriptInfo.version })

send(EVENT_NAMES.inited, {
  openDevTools: false,
  sources: {
    wy: { name: 'wy', type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac'] },
    kw: { name: 'kw', type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k'] },
    tx: { name: 'tx', type: 'music', actions: ['musicUrl', 'lyric'], qualitys: ['128k', '999k'] },
    xx: { name: 'xx', type: 'music', actions: ['musicUrl'], qualitys: ['128k'] },
  },
})
