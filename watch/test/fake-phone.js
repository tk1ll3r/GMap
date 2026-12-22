// Stands in for '@system.interconnect' in demo builds: plays recorded messages once the page says hello.
import { script } from './demo-script.js'

let started = false
const link = {
  send({ data }) {
    console.log('to phone: ' + JSON.stringify(data))
    if (started || data.t !== 'HELLO') return
    started = true
    script.forEach(([at, message]) => setTimeout(() => link.onmessage && link.onmessage({ data: JSON.stringify(message) }), at))
  }
}

export default { instance: () => link }
