for (const snippet of document.querySelectorAll('.snippet')) {
  if (!navigator.clipboard) break
  const copy = snippet.querySelector('button')
  copy.hidden = false
  let timer
  copy.addEventListener('click', async () => {
    const code = snippet.querySelector('code')
    try {
      await navigator.clipboard.writeText(code.textContent)
      copy.textContent = 'Copied!'
    } catch {
      window.getSelection().selectAllChildren(code)
      copy.textContent = 'Press ⌘C'
    }
    clearTimeout(timer)
    timer = setTimeout(() => { copy.textContent = 'Copy' }, 2000)
  })
}
