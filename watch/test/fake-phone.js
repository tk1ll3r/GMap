// Stands in for '@system.interconnect' in demo builds: plays recorded messages once the page says hello.
import * as demo from './demo-script.js'

const { script } = demo
const play = (list) => list.forEach(([at, message]) => setTimeout(() => link.onmessage && link.onmessage({ data: JSON.stringify(message) }), at))

let started = false
const link = {
  send({ data }) {
    console.log('to phone: ' + JSON.stringify(data))
    // `answer`: what the phone says to a shake.
    if (data.p && data.p.do === 'shake' && demo.answer) play(demo.answer())
    if (started || data.t !== 'HELLO') return
    started = true
    play(script)
  }
}

export default { instance: () => link }
