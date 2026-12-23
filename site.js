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

  const still = matchMedia('(prefers-reduced-motion: reduce)');
  const tall = matchMedia('(min-width: 861px) and (min-height: 800px)');
  const root = document.documentElement, tour = document.querySelector('#tour>.wrap'), stage = document.querySelector('.stage');
  const bar = document.querySelector('header').appendChild(document.createElement('span'));
  bar.className = 'progress';
  bar.setAttribute('aria-hidden', true);
  let current = 0, queued = false;
  const clamp = n => Math.min(1, Math.max(0, n));
  // How far the pinned tour can travel, and where it starts.
  const travel = () => [tour.getBoundingClientRect().top + scrollY - 64, tour.offsetHeight - (innerHeight - 64)];
  const frame = () => {
    queued = false;
    root.style.setProperty('--read', clamp(scrollY / (root.scrollHeight - innerHeight)));
    stage.style.setProperty('--s', clamp(scrollY / Math.min(480, innerHeight * .6)));
    if (!root.classList.contains('pinned')) return;
    const [start, length] = travel();
    const index = Math.floor(clamp((scrollY - start) / length) * (tabs.length - .001));
    if (index !== current) select(current = index);
  };
  const queue = () => { if (!queued) { queued = true; requestAnimationFrame(frame); } };
  const mode = () => { root.classList.toggle('pinned', tall.matches && !still.matches); queue(); };
  addEventListener('scroll', queue, { passive: true });
  addEventListener('resize', queue);
  tall.addEventListener('change', mode);
  still.addEventListener('change', mode);
  mode();

  // While pinned, the scroll position picks the part, so choosing a tab moves there.
  const jump = index => {
    if (!root.classList.contains('pinned')) return;
    const [start, length] = travel();
    current = index;
    scrollTo({ top: start + (index + .5) / tabs.length * length, behavior: 'instant' });
  };
  tabs.forEach((tab, i) => {
    tab.addEventListener('click', () => jump(i));
    tab.addEventListener('keydown', () => setTimeout(() => { const at = tabs.indexOf(document.activeElement); if (at >= 0 && at !== current) jump(at); }));
  });

  // Pieces rise in, bars grow and figures count up as they arrive. Nothing is hidden beforehand.
  const ease = 'cubic-bezier(.2,.7,.2,1)';
  const count = element => {
    const node = element.firstChild, text = node?.nodeType === 3 ? node.textContent : '';
    const found = text.match(/^(\D*)(\d[\d,]*(?:\.\d+)?)(.*)$/s);
    if (!found) return;
    const [, before, figure, after] = found, end = +figure.replace(/,/g, ''), places = (figure.split('.')[1] || '').length;
    let began;
    const step = now => {
      began ??= now;
      const t = clamp((now - began) / 900), value = end * (1 - (1 - t) ** 3);
      node.textContent = t === 1 ? text : before + value.toLocaleString('en-US', { minimumFractionDigits: places, maximumFractionDigits: places }) + after;
      if (t < 1) requestAnimationFrame(step);
    };
    requestAnimationFrame(step);
  };
  const arrive = new WeakSet();
  const watch = new IntersectionObserver(entries => {
    let order = 0;
    entries.forEach(({ target, isIntersecting }) => {
      // Whatever is on screen at load stays as it is.
      if (!arrive.has(target)) { arrive.add(target); if (isIntersecting) watch.unobserve(target); return; }
      if (!isIntersecting) return;
      watch.unobserve(target);
      if (still.matches) return;
      const delay = Math.min(order++ * 90, 360);
      target.animate([{ opacity: 0, translate: '0 48px' }, { opacity: 1, translate: '0 0' }], { duration: 700, delay, easing: ease, fill: 'backwards' });
      all('.meter i', target).forEach((meter, i) => meter.animate([{ width: '0%' }, { width: meter.style.getPropertyValue('--w') }], { duration: 1100, delay: delay + 200 + i * 150, easing: ease, fill: 'backwards' }));
      all('.bar b, td, h3 span', target).forEach(count);
    });
  });
  all('section .split, .table tbody tr, .trade>div, .group, .way, details, footer .wrap').filter(e => !e.closest('#tour')).forEach(e => watch.observe(e));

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
