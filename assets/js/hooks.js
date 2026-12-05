// Client-side behaviour for Aperture. Kept deliberately small: LiveView owns state.

const reducedMotion = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches

// Swipeable media with counter/dots, prev/next buttons and double-tap to like.
export const Carousel = {
  mounted() {
    this.track = this.el.querySelector("[data-track]")
    this.counter = this.el.querySelector("[data-counter]")
    this.dots = this.el.querySelectorAll("[data-dots] > span")
    this.total = this.track.children.length
    this.index = 0

    this.onScroll = () => {
      const i = Math.round(this.track.scrollLeft / Math.max(this.track.clientWidth, 1))
      if (i !== this.index) this.go(i, false)
    }
    this.track.addEventListener("scroll", this.onScroll, {passive: true})

    this.el.querySelector("[data-prev]")?.addEventListener("click", () => this.go(this.index - 1))
    this.el.querySelector("[data-next]")?.addEventListener("click", () => this.go(this.index + 1))
    this.track.addEventListener("keydown", e => {
      if (e.key === "ArrowRight") { e.preventDefault(); this.go(this.index + 1) }
      if (e.key === "ArrowLeft") { e.preventDefault(); this.go(this.index - 1) }
    })

    let lastTap = 0
    this.track.addEventListener("click", e => {
      const now = Date.now()
      if (now - lastTap < 300) { this.burst(); lastTap = 0 } else { lastTap = now }
    })
    this.track.addEventListener("dblclick", e => e.preventDefault())
    this.sync()
  },
  updated() {
    this.total = this.track.children.length
    this.sync()
  },
  go(i, scroll = true) {
    this.index = Math.max(0, Math.min(this.total - 1, i))
    if (scroll) this.track.scrollTo({left: this.index * this.track.clientWidth, behavior: reducedMotion() ? "auto" : "smooth"})
    this.sync()
  },
  sync() {
    if (this.counter) this.counter.textContent = `${this.index + 1}/${this.total}`
    this.dots.forEach((d, i) => { d.style.opacity = i === this.index ? "1" : "0.5" })
    this.el.querySelectorAll("video").forEach((v, i) => {
      if (i === this.index && v.hasAttribute("autoplay")) v.play().catch(() => {})
      else if (i !== this.index) v.pause()
    })
  },
  burst() {
    const heart = this.el.querySelector("[data-heart]")
    if (heart) {
      heart.classList.remove("hidden", "heart-pop")
      heart.style.display = "grid"
      void heart.offsetWidth
      heart.classList.add("heart-pop")
      setTimeout(() => { heart.style.display = "none" }, 950)
    }
    this.pushEvent(this.el.dataset.likeEvent || "post:like", {id: this.el.dataset.postId, double_tap: true})
  }
}

// Reels: play the reel in view, pause the rest, report a view once per reel.
export const Reels = {
  mounted() {
    this.seen = new Set()
    this.muted = true
    this.observer = new IntersectionObserver(entries => {
      entries.forEach(entry => {
        const video = entry.target.querySelector("video")
        if (!video) return
        if (entry.isIntersecting && entry.intersectionRatio > 0.6) {
          video.muted = this.muted
          video.play().catch(() => {})
          const id = entry.target.dataset.reelId
          if (id && !this.seen.has(id)) { this.seen.add(id); this.pushEvent("reel:viewed", {id}) }
          if (id) history.replaceState(history.state, "", `/reels/${id}`)
        } else {
          video.pause()
        }
      })
    }, {threshold: [0, 0.6, 1]})
    this.observe()
    this.el.addEventListener("click", e => {
      const toggle = e.target.closest("[data-mute]")
      if (toggle) {
        this.muted = !this.muted
        this.el.querySelectorAll("video").forEach(v => { v.muted = this.muted })
        this.el.querySelectorAll("[data-mute]").forEach(b => b.dataset.state = this.muted ? "muted" : "sound")
        return
      }
      const video = e.target.closest("[data-reel-id]")?.querySelector("video")
      if (video && e.target.tagName === "VIDEO") { video.paused ? video.play() : video.pause() }
    })
    const startId = this.el.dataset.startId
    if (startId) document.getElementById(`reel-${startId}`)?.scrollIntoView()
  },
  updated() { this.observe() },
  destroyed() { this.observer.disconnect() },
  observe() { this.el.querySelectorAll("[data-reel-id]").forEach(el => this.observer.observe(el)) }
}

// Story viewer: timed progress, tap left/right, hold to pause, keyboard.
export const StoryPlayer = {
  mounted() {
    this.paused = false
    this.bind()
    this.handleKey = e => {
      if (e.target.closest("input, textarea")) return
      if (e.key === "ArrowRight") this.pushEvent("next", {})
      if (e.key === "ArrowLeft") this.pushEvent("prev", {})
      if (e.key === "Escape") this.pushEvent("close", {})
      if (e.key === " ") { e.preventDefault(); this.togglePause() }
    }
    window.addEventListener("keydown", this.handleKey)
  },
  updated() { this.bind() },
  destroyed() {
    window.removeEventListener("keydown", this.handleKey)
    clearTimeout(this.timer)
  },
  bind() {
    clearTimeout(this.timer)
    const bar = this.el.querySelector("[data-active-progress]")
    const video = this.el.querySelector("video[data-story-video]")
    const input = this.el.querySelector("[data-reply]")
    if (input) {
      input.onfocus = () => this.setPaused(true)
      input.onblur = () => this.setPaused(false)
    }
    const stage = this.el.querySelector("[data-stage]")
    if (stage) {
      stage.onpointerdown = () => { this.holdStart = Date.now(); this.setPaused(true) }
      stage.onpointerup = e => {
        const held = Date.now() - (this.holdStart || 0) > 250
        this.setPaused(false)
        if (held) return
        const rect = stage.getBoundingClientRect()
        this.pushEvent(e.clientX - rect.left < rect.width / 3 ? "prev" : "next", {})
      }
    }
    if (video) {
      const start = () => {
        const seconds = Math.min(Math.max(video.duration || 15, 3), 60)
        if (bar) bar.style.setProperty("--story-duration", `${seconds}s`)
        video.play().catch(() => {})
      }
      video.readyState >= 1 ? start() : video.addEventListener("loadedmetadata", start, {once: true})
      video.onended = () => this.pushEvent("next", {})
    } else if (bar) {
      bar.addEventListener("animationend", () => this.pushEvent("next", {}), {once: true})
    }
  },
  togglePause() { this.setPaused(!this.paused) },
  setPaused(p) {
    this.paused = p
    this.el.classList.toggle("story-progress-paused", p)
    const video = this.el.querySelector("video[data-story-video]")
    if (video) p ? video.pause() : video.play().catch(() => {})
  }
}

// Fills hidden inputs with the browser's timezone offset so local datetimes map to UTC.
export const TzOffset = {
  mounted() { this.set() },
  updated() { this.set() },
  set() {
    const offset = new Date().getTimezoneOffset()
    this.el.querySelectorAll("[data-tz-offset]").forEach(i => { i.value = offset })
    this.el.querySelectorAll("[data-local-time]").forEach(el => {
      const d = new Date(el.dataset.localTime)
      if (!isNaN(d)) el.textContent = d.toLocaleString(undefined, {dateStyle: "medium", timeStyle: "short"})
    })
  }
}

// Keeps a chat thread pinned to the newest message.
export const ScrollBottom = {
  mounted() { this.scroll() },
  updated() {
    const nearBottom = this.el.scrollHeight - this.el.scrollTop - this.el.clientHeight < 200
    if (nearBottom) this.scroll()
  },
  scroll() { this.el.scrollTop = this.el.scrollHeight }
}

// Copies data-copy (or the target element's text) to the clipboard.
export const Copy = {
  mounted() {
    this.el.addEventListener("click", () => {
      const text = this.el.dataset.copy || document.querySelector(this.el.dataset.copyTarget)?.textContent || ""
      navigator.clipboard?.writeText(text.trim()).then(() => {
        const label = this.el.dataset.copiedLabel || "Copied"
        const original = this.el.innerHTML
        this.el.textContent = label
        setTimeout(() => { this.el.innerHTML = original }, 1500)
      })
    })
  }
}

// Enter submits, Shift+Enter adds a newline.
export const SubmitOnEnter = {
  mounted() {
    this.el.addEventListener("keydown", e => {
      if (e.key === "Enter" && !e.shiftKey && !e.isComposing) {
        e.preventDefault()
        this.el.form?.requestSubmit()
      }
    })
  }
}

// Edit form: show the stored UTC display date in local time, and remember whether it changed.
export const EditDate = {
  mounted() {
    const offset = new Date().getTimezoneOffset()
    this.el.querySelectorAll("[data-tz-offset]").forEach(i => { i.value = offset })
    const utc = this.el.querySelector("[name='post[display_utc]']")?.value
    const input = this.el.querySelector("input[type=datetime-local]")
    if (utc && input) {
      const d = new Date(utc)
      input.value = new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 16)
    }
    input?.addEventListener("input", () => {
      const touched = this.el.querySelector("[data-touched]")
      if (touched) touched.value = "true"
    })
  }
}

// ── Passkeys (WebAuthn) ─────────────────────────────────────────────────────
// The server creates the challenge and checks the answer; these hooks only
// carry bytes between it and the browser's passkey prompt.

const fromB64 = s => {
  const pad = "=".repeat((4 - (s.length % 4)) % 4)
  const bin = atob((s + pad).replace(/-/g, "+").replace(/_/g, "/"))
  return Uint8Array.from(bin, c => c.charCodeAt(0)).buffer
}

const toB64 = buf =>
  btoa(String.fromCharCode(...new Uint8Array(buf)))
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/, "")

const passkeysSupported = () =>
  typeof window.PublicKeyCredential !== "undefined" && !!navigator.credentials

// Signs in with a passkey: <button phx-hook="PasskeyAuth" id="...">.
export const PasskeyAuth = {
  mounted() {
    if (!passkeysSupported()) {
      this.el.disabled = true
      this.el.title = "This browser doesn't support passkeys"
      return
    }
    this.el.addEventListener("click", () => {
      this.pushEvent("passkey_begin", {}, async ({options}) => {
        try {
          const cred = await navigator.credentials.get({
            publicKey: {
              ...options,
              challenge: fromB64(options.challenge),
              allowCredentials: options.allowCredentials.map(c => ({...c, id: fromB64(c.id)}))
            }
          })
          this.pushEvent("passkey_finish", {
            rawId: toB64(cred.rawId),
            authenticatorData: toB64(cred.response.authenticatorData),
            signature: toB64(cred.response.signature),
            clientDataJSON: toB64(cred.response.clientDataJSON)
          })
        } catch (_e) {
          this.pushEvent("passkey_cancel", {})
        }
      })
    })
  }
}

// Adds a passkey: <button phx-hook="PasskeyRegister" id="..." data-name-input="#id">.
export const PasskeyRegister = {
  mounted() {
    if (!passkeysSupported()) {
      this.el.disabled = true
      this.el.title = "This browser doesn't support passkeys"
      return
    }
    this.el.addEventListener("click", () => {
      const input = this.el.dataset.nameInput && document.querySelector(this.el.dataset.nameInput)
      const name = input ? input.value : ""
      this.pushEvent("passkey_register_begin", {}, async ({options}) => {
        try {
          const cred = await navigator.credentials.create({
            publicKey: {
              ...options,
              challenge: fromB64(options.challenge),
              user: {...options.user, id: fromB64(options.user.id)},
              excludeCredentials: options.excludeCredentials.map(c => ({...c, id: fromB64(c.id)})),
              pubKeyCredParams: [{type: "public-key", alg: -7}, {type: "public-key", alg: -257}],
              authenticatorSelection: {residentKey: "preferred", userVerification: "preferred"},
              attestation: "none"
            }
          })
          this.pushEvent("passkey_register_finish", {
            name,
            attestationObject: toB64(cred.response.attestationObject),
            clientDataJSON: toB64(cred.response.clientDataJSON)
          })
        } catch (_e) {
          this.pushEvent("passkey_cancel", {})
        }
      })
    })
  }
}
