// Detects a deliberate two-shake gesture from accelerometer samples.
// The sensor API has used both g and m/s² units on Vela firmware, so samples
// are normalised before the high-pass filter is applied.
export class ShakeDetector {
  constructor({ onShake = () => {}, now = () => Date.now(), threshold = 0.62,
    minGap = 100, maxGap = 900, cooldown = 2000 } = {}) {
    this.onShake = onShake
    this.now = now
    this.threshold = threshold
    this.minGap = minGap
    this.maxGap = maxGap
    this.cooldown = cooldown
    this.reset()
  }

  reset() {
    this.baseline = 1
    this.lastPeak = null
    this.lastShake = -Infinity
  }

  // Returns true when this sample completes a gesture.
  feed(sample, at = this.now()) {
    const x = Number(sample && (sample.x ?? sample.accelerationX))
    const y = Number(sample && (sample.y ?? sample.accelerationY))
    const z = Number(sample && (sample.z ?? sample.accelerationZ))
    if (![x, y, z].every(Number.isFinite)) return false

    let magnitude = Math.sqrt(x * x + y * y + z * z)
    // Vela builds have returned either g or m/s². Values above 5 are clearly
    // m/s² for a wrist-worn accelerometer.
    if (magnitude > 5) magnitude /= 9.80665
    this.baseline += (magnitude - this.baseline) * 0.12
    const peak = Math.abs(magnitude - this.baseline) >= this.threshold
    if (!peak) {
      if (this.lastPeak !== null && at - this.lastPeak > this.maxGap) this.lastPeak = null
      return false
    }

    if (this.lastPeak !== null && at - this.lastPeak >= this.minGap && at - this.lastPeak <= this.maxGap) {
      this.lastPeak = null
      if (at - this.lastShake < this.cooldown) return false
      this.lastShake = at
      this.onShake(at)
      return true
    }
    this.lastPeak = at
    return false
  }
}
