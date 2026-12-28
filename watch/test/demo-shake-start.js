// For scripts/band-demo.sh: a shake of the waiting page brings up the HUD, where the phone waits for the next one, on the road does not, and at a
// red light does again. All of it with the sensor asked for once: a real Band goes down when a page asks a second time.
const box = { arrow: [66, 90, 80, 80], distance: [6, 180, 200, 58, 54], street: [6, 250, 200, 60, 26] }
const update = (p) => ({ t: 'NAVIGATION_UPDATE', p })
export const script = [[0, { t: 'HELLO_ACK', p: { idle: 1, shake: 8, hint: 'Lắc hai cái để bật HUD', busy: 'Đang bật HUD…' } }]]
let isUp = false
export const answer = () => {
  if (isUp) return [[50, { t: 'ALERT', p: { title: 'Giọng đọc', text: 'Đã tắt', calm: 1 } }]]
  isUp = true
  return [
    [100, { t: 'SESSION_STARTED', p: { to: 'HUD', id: 'a', shake: 8 } }],
    [130, update({ hud: 1, turn: 'right', dist: '300 m', street: 'Lê Lợi', kph: 0, shake: 8, box })],
    [6000, update({ kph: 30, shake: -1 })],
    [9000, update({ kph: 0, shake: 8 })]
  ]
}
