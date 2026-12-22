// Describes a Band 10 to the emulator. Runs in the container, with everything under /emu.
const root = '/usr/local/lib/node_modules/aiot-toolkit/node_modules/@aiot-toolkit/emulator'
const { VvdManager } = require(root)
const manager = new VvdManager({ vvdHome: '/emu/vvd', sdkHome: '/emu/sdk' })
const made = manager.createVvd({
  name: 'band10', arch: 'arm', width: '212', height: '520', shape: 'pill-shaped', flavor: 'band', density: '320',
  imageDir: '/emu/sdk/system-images/vela-watch-5.0', customLcdRadius: '', imageType: 'vela-watch-5.0'
})
if (!made) process.exit(1)
// Asking for the start command is what copies the disk images next to the description.
manager.getVvdStartCmd({ vvdName: 'band10', qtHideWindow: true, grpcPort: 8554, serialPort: 5554, debugPort: 10055 })
