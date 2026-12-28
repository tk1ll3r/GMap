// For scripts/band-demo.sh: a ride at a red light, where the phone waits for a shake, and nine seconds later on the road again, where it does not.
const box = { arrow: [66, 90, 80, 80], distance: [6, 180, 200, 58, 54], street: [6, 250, 200, 60, 26], win: undefined }
export const script = [
  [0, { t: 'HELLO_ACK', p: { idle: 0, shake: 8 } }],
  [50, { t: 'SESSION_STARTED', p: { to: 'Nhà', id: 'a' } }],
  [100, { t: 'NAVIGATION_UPDATE', p: { turn: 'right', dist: '300 m', street: 'Lê Lợi', kph: 0, shake: 8, box } }],
  [200, { t: 'ALERT', p: { title: 'Giọng đọc', text: 'Đã tắt', calm: 1 } }],
  [9000, { t: 'NAVIGATION_UPDATE', p: { kph: 30, shake: 0 } }]
]
