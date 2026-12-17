let scrollFrame

function stopAnchorScroll() {
  cancelAnimationFrame(scrollFrame)
}

for (const event of ['wheel', 'touchstart', 'popstate']) {
  window.addEventListener(event, stopAnchorScroll, { passive: true })
}

const navigationKeys = new Set(['ArrowUp', 'ArrowDown', 'PageUp', 'PageDown', 'Home', 'End', ' ', 'Tab'])
window.addEventListener('keydown', event => {
  if (!event.defaultPrevented && navigationKeys.has(event.key)) stopAnchorScroll()
})

document.addEventListener('click', event => {
  const link = event.target.closest('a[href^="#"]')
  if (!link || event.defaultPrevented || event.button !== 0 ||
      event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return

  stopAnchorScroll()
  if (matchMedia('(prefers-reduced-motion: reduce)').matches) return
  const target = document.getElementById(link.hash.slice(1))
  if (!target) return

  if (location.hash !== link.hash) history.pushState(null, '', link.hash)
  event.preventDefault()
  if (!target.hasAttribute('tabindex')) {
    target.tabIndex = -1
    target.addEventListener('blur', () => target.removeAttribute('tabindex'), { once: true })
  }
  target.focus({ preventScroll: true })

  const start = scrollY
  const margin = parseFloat(getComputedStyle(target).scrollMarginTop)
  const top = start + target.getBoundingClientRect().top - margin
  const end = Math.max(0, Math.min(top, document.documentElement.scrollHeight - innerHeight))
  const started = performance.now()
  function step(now) {
    const progress = Math.min(1, Math.max(0, now - started) / 280)
    scrollTo(0, start + (end - start) * (1 - (1 - progress) ** 3))
    if (progress < 1) scrollFrame = requestAnimationFrame(step)
  }
  scrollFrame = requestAnimationFrame(step)
})
