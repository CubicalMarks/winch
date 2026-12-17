// Apply the saved preference before the page paints. Otherwise follow the OS.
const systemTheme = matchMedia('(prefers-color-scheme: dark)')
const themeKey = 'winch-theme'
let preference = 'system'

function readPreference() {
  try {
    const saved = localStorage.getItem(themeKey)
    preference = saved === 'light' || saved === 'dark' ? saved : 'system'
  } catch {
    // Keep the in-page choice if storage is unavailable.
  }
}

function applyTheme() {
  const system = systemTheme.matches ? 'dark' : 'light'
  document.documentElement.style.colorScheme = preference === 'system' ? system : preference

  const toggle = document.querySelector('#theme')
  if (!toggle) return
  const opposite = systemTheme.matches ? 'light' : 'dark'
  const next = preference === 'system' ? opposite : preference === opposite ? system : 'system'
  toggle.dataset.mode = preference
  toggle.dataset.next = next
  toggle.title = `Current theme: ${preference}. Switch to ${next} mode`
  toggle.setAttribute('aria-label', toggle.title)
}

readPreference()
applyTheme()
systemTheme.addEventListener('change', applyTheme)
window.addEventListener('storage', event => {
  if (event.key === themeKey || event.key === null) {
    readPreference()
    applyTheme()
  }
})
window.addEventListener('pageshow', event => {
  if (event.persisted) readPreference()
  applyTheme()
})

document.addEventListener('DOMContentLoaded', () => {
  const toggle = document.querySelector('#theme')
  toggle.addEventListener('click', () => {
    preference = toggle.dataset.next
    applyTheme()
    try {
      if (preference === 'system') localStorage.removeItem(themeKey)
      else localStorage.setItem(themeKey, preference)
    } catch {
      // The selected theme still applies for this page.
    }
  })
  applyTheme()
  toggle.hidden = false
})
