const topics = document.querySelector('#topics')
const contents = document.querySelector('#contents')
const links = [...contents.querySelectorAll('a')]
const headings = links.map(link => document.getElementById(link.hash.slice(1)))

topics.hidden = false
topics.addEventListener('click', () => {
  topics.setAttribute('aria-expanded', String(topics.getAttribute('aria-expanded') !== 'true'))
})
contents.addEventListener('click', event => {
  if (event.target.closest('a')) topics.setAttribute('aria-expanded', 'false')
})
contents.addEventListener('keydown', event => {
  if (event.key === 'Escape' && topics.getAttribute('aria-expanded') === 'true') {
    topics.setAttribute('aria-expanded', 'false')
    topics.focus()
  }
})

let current
function markTopic() {
  const index = headings.findLastIndex(heading => heading.getBoundingClientRect().top <= 100)
  const link = links[index]
  if (link === current) return
  current?.removeAttribute('aria-current')
  current = link
  current?.setAttribute('aria-current', 'location')
  topics.textContent = current?.textContent ?? 'On this page'
}

markTopic()
window.addEventListener('scroll', markTopic, { passive: true })
window.addEventListener('resize', markTopic)
