// Stands in for '@system.interconnect' in demo builds: plays recorded messages once the page says hello.
import * as demo from './demo-script.js'

const { script } = demo
const play = (list) => list.forEach(([at, message]) => setTimeout(() => link.onmessage && link.onmessage({ data: JSON.stringify(message) }), at))

let started = false, from = 0
const link = {
  send({ data, fail }) {
    // `opens`: milliseconds until the channel of a page that has just opened takes anything, as on a real Band.
    from = from || Date.now()
    if (demo.opens && Date.now() - from < demo.opens) return setTimeout(() => fail && fail('closed', 1006), 5)
    console.log('to phone: ' + JSON.stringify(data))
    // `answer`: what the phone says to a shake.
    if (data.p && data.p.do === 'shake' && demo.answer) play(demo.answer())
    if (started || data.t !== 'HELLO') return
    started = true
    play(script)
  }
}

export default { instance: () => link }
