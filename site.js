// Enhancements only: without this file every part, link and screenshot still works.
(() => {
  const all = (selector, root = document) => [...root.querySelectorAll(selector)];

  // The menu on narrow screens.
  const menu = document.querySelector('.menu'), nav = document.getElementById('menu');
  const toggle = open => {
    nav.classList.toggle('open', open);
    menu.setAttribute('aria-expanded', open);
    menu.textContent = open ? 'Close' : 'Menu';
  };
  menu.addEventListener('click', () => toggle(!nav.classList.contains('open')));
  nav.addEventListener('click', e => { if (e.target.closest('a')) toggle(false); });
  document.querySelector('.install').addEventListener('click', () => toggle(false));
  addEventListener('keydown', e => { if (e.key === 'Escape' && nav.classList.contains('open')) { toggle(false); menu.focus(); } });

  // Mark the section being read. The test results belong to Save mode.
  const links = all('nav a[href^="#"], .install');
  const marks = [['tour', '#tour'], ['save', '#save'], ['test', '#save'], ['install', '#install'], ['faq', '#faq']];
  const scrolled = () => {
    const current = marks.filter(([id]) => document.getElementById(id)?.getBoundingClientRect().top < innerHeight / 2).pop();
    links.forEach(a => a.hash === current?.[1] ? a.setAttribute('aria-current', 'true') : a.removeAttribute('aria-current'));
  };
  addEventListener('scroll', scrolled, { passive: true });
  addEventListener('resize', scrolled);
  scrolled();

  // Panel tour tabs: arrows, Home and End move between them.
  const tabs = all('[role=tab]'), screen = document.querySelector('.screen'), full = +screen.dataset.height;
  const parts = tabs.map(tab => document.getElementById(tab.getAttribute('aria-controls')));
  const select = index => {
    tabs.forEach((tab, i) => {
      tab.setAttribute('aria-selected', i === index);
      tab.tabIndex = i === index ? 0 : -1;
      parts[i].hidden = i !== index;
    });
    screen.style.setProperty('--top', `${tabs[index].dataset.y / full * 100}%`);
    screen.style.setProperty('--h', `${tabs[index].dataset.h / full * 100}%`);
  };
  parts.forEach((part, i) => {
    part.setAttribute('role', 'tabpanel');
    part.setAttribute('aria-labelledby', tabs[i].id);
    part.tabIndex = 0;
  });
  tabs.forEach((tab, i) => {
    tab.addEventListener('click', () => select(i));
    tab.addEventListener('keydown', e => {
      const next = { ArrowRight: i + 1, ArrowDown: i + 1, ArrowLeft: i - 1, ArrowUp: i - 1, Home: 0, End: tabs.length - 1 }[e.key];
      if (next === undefined) return;
      e.preventDefault();
      const index = (next + tabs.length) % tabs.length;
      select(index);
      tabs[index].focus();
    });
  });
  select(0);

  // Screenshots open larger in place.
  const viewer = document.querySelector('.viewer');
  if (viewer.showModal) {
    all('.zoom').forEach(link => link.addEventListener('click', e => {
      if (e.metaKey || e.ctrlKey || e.shiftKey) return;
      e.preventDefault();
      const image = viewer.querySelector('img'), small = link.querySelector('img');
      image.src = link.href;
      image.alt = small.alt;
      image.style.maxWidth = `${small.getAttribute('width') / 2 * (small.getAttribute('width') > 1000 ? 1.25 : 1.5)}px`;
      image.classList.toggle('wide', small.getAttribute('width') > 1000);
      viewer.querySelector('span').textContent = link.parentElement.querySelector('figcaption').textContent;
      viewer.showModal();
    }));
    viewer.addEventListener('click', e => { if (e.target === viewer) viewer.close(); });
  }

  // Copy the install lines, and say so.
  let timer;
  all('.copy').forEach(button => button.addEventListener('click', async () => {
    const said = document.getElementById('copied');
    try {
      await navigator.clipboard.writeText(document.getElementById(button.dataset.from).textContent);
      said.textContent = 'Copied';
    } catch { said.textContent = 'Select the lines and copy them'; }
    clearTimeout(timer);
    timer = setTimeout(() => said.textContent = '', 2000);
  }));
})();
