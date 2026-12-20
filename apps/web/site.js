const toggle = document.querySelector('.toggle');
const nav = document.querySelector('nav');

function setMenu(open) {
  toggle.setAttribute('aria-expanded', String(open));
  nav.classList.toggle('open', open);
}

toggle.addEventListener('click', () => setMenu(!nav.classList.contains('open')));
document.addEventListener('click', event => {
  if (!toggle.contains(event.target)) setMenu(false);
});
document.addEventListener('keydown', event => {
  if (event.key === 'Escape' && nav.classList.contains('open')) {
    setMenu(false);
    toggle.focus();
  }
});

// Each pitch slide is a section of the landing page, addressable by URL.
const slides = [...document.querySelectorAll('[data-slide]')];
const previous = document.querySelector('.prev');
const next = document.querySelector('.next');
const progress = document.querySelector('.progress');
const cue = document.querySelector('.cue');
let current = -1;

const links = slides.map((slide, index) => {
  const link = document.createElement('a');
  link.href = '#pitch-' + (index + 1);
  link.setAttribute('aria-label', (index + 1) + '. ' + slide.dataset.slide);
  link.addEventListener('click', event => {
    event.preventDefault();
    moveTo(index);
  });
  progress.append(link);
  return link;
});

function renderPitch() {
  const index = links.findIndex(link => link.hash === location.hash);
  if (index === current) return;
  current = index;
  document.body.classList.toggle('presenting', current >= 0);
  slides.forEach((slide, i) => {
    slide.hidden = current >= 0 && i !== current;
    links[i].setAttribute('aria-current', i === current ? 'step' : 'false');
  });
  if (current < 0) {
    document.querySelector('.brand').focus({preventScroll: true});
    document.getElementById(location.hash.slice(1))?.scrollIntoView({behavior:'instant'});
    return;
  }
  const slide = slides[current];
  cue.textContent = (current + 1) + ' / ' + slides.length + '   ·   ' + slide.dataset.slide;
  previous.disabled = current === 0;
  next.firstChild.textContent = current === slides.length - 1 ? 'Finish ' : 'Next ';
  slide.tabIndex = -1;
  slide.focus({preventScroll: true});
  window.scrollTo({top: 0, behavior: 'instant'});
}

function moveTo(index) {
  if (index < 0) return;
  history.replaceState(null, '', links[index]?.hash || '#top');
  renderPitch();
}

previous.addEventListener('click', () => moveTo(current - 1));
next.addEventListener('click', () => moveTo(current + 1));
document.querySelector('.exit').addEventListener('click', event => {
  event.preventDefault();
  moveTo(slides.length);
});
window.addEventListener('hashchange', renderPitch);
document.addEventListener('keydown', event => {
  if (current < 0 || event.ctrlKey || event.altKey || event.metaKey) return;
  if (event.key === 'Escape') moveTo(slides.length);
  if (event.key === 'ArrowRight' || event.key === 'ArrowLeft') {
    event.preventDefault();
    moveTo(current + (event.key === 'ArrowRight' ? 1 : -1));
  }
});
renderPitch();
