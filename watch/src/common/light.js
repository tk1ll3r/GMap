// How bright the glass is. `system` is '@system.brightness', which demo builds and some Bands lack.

// Percent while dimmed between two turns: still readable in the shade.
export const DIM = 12

export class Light {
  constructor(system) {
    this.system = system
    this.before = null
    this.now = 0
  }
  // want: percent, or 0 for what the Band itself would do. awake: keep the glass from going out.
  set(want, awake) {
    if (!this.system) return
    if (awake !== this.awake) {
      this.awake = awake
      this.system.setKeepScreenOn({ keepScreenOn: awake, fail: (e, code) => console.log('light failed: ' + code) })
    }
    if (want === this.now) return
    this.now = want
    if (want) this.remember(() => this.apply())
    else this.restore()
  }
  // Leaves the Band as it was found.
  release() {
    if (!this.system) return
    this.set(0, false)
  }
  apply() {
    if (!this.now) return
    const value = Math.round(this.now * 2.55)
    this.system.setMode({ mode: 0, complete: () => this.system.setValue({ value }) })
  }
  restore() {
    if (!this.before) return
    const { mode, value } = this.before
    this.system.setValue({ value, complete: () => this.system.setMode({ mode }) })
  }
  remember(then) {
    if (this.before) return then()
    this.system.getMode({
      success: ({ mode }) => this.system.getValue({
        success: ({ value }) => {
          this.before = { mode, value }
          then()
        }
      })
    })
  }
}
