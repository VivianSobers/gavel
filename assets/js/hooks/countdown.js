export default {
  mounted() {
    this.tick()
    this.timer = setInterval(() => this.tick(), 250)
  },

  updated() {
    this.tick()
  },

  destroyed() {
    clearInterval(this.timer)
  },

  tick() {
    const seconds = Math.ceil((Number(this.el.dataset.endsAt) - Date.now()) / 1000)
    if (seconds <= 0) {
      this.el.textContent = "Closing..."
      return
    }

    const days = Math.floor(seconds / 86400)
    const hours = Math.floor(seconds % 86400 / 3600)
    const minutes = Math.floor(seconds % 3600 / 60)
    const pad = value => String(value).padStart(2, "0")
    const remaining = days > 0 ? `${days}d ${pad(hours)}h`
      : hours > 0 ? `${hours}h ${pad(minutes)}m ${pad(seconds % 60)}s`
      : minutes > 0 ? `${minutes}m ${pad(seconds % 60)}s`
      : `${seconds}s`

    this.el.textContent = `Ends in ${remaining}`
  },
}
