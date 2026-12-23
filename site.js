// Small enhancements only: the page reads the same without this file.
(() => {
  const all = (selector, root = document) => [...root.querySelectorAll(selector)];

  // Reveal blocks as they arrive.
  const seen = new IntersectionObserver(entries => entries.forEach(e => {
    if (e.isIntersecting || e.boundingClientRect.top < 0) { e.target.classList.add('in'); seen.unobserve(e.target); }
  }), { rootMargin: '0px 0px -8% 0px' });
  all('.reveal').forEach(el => seen.observe(el));

  // Mark the current section in the header.
  const links = all('header nav a[href^="#"]');
  const scrolled = () => {
    const current = links.filter(a => document.querySelector(a.hash)?.getBoundingClientRect().top < innerHeight / 2).pop();
    links.forEach(a => a === current ? a.setAttribute('aria-current', 'true') : a.removeAttribute('aria-current'));
  };
  addEventListener('scroll', scrolled, { passive: true });
  addEventListener('resize', scrolled);
  scrolled();

  // Panel tour: scrolling lights that part of the screenshot.
  const steps = all('.step'), screen = document.querySelector('.screen');
  if (steps.length && screen) {
    const full = +screen.dataset.height;
    const show = step => {
      const top = +step.dataset.y, height = +step.dataset.h;
      steps.forEach(s => s === step ? s.setAttribute('aria-current', 'step') : s.removeAttribute('aria-current'));
      screen.style.setProperty('--top', `${top / full * 100}%`);
      screen.style.setProperty('--h', `${height / full * 100}%`);
      screen.style.setProperty('--px-h', height);
    };
    // The current step is the last one above a line: mid-screen, or lower on phones under the sticky screenshot.
    const wide = matchMedia('(min-width: 861px)');
    const follow = () => {
      const line = innerHeight * (wide.matches ? .52 : .71);
      const step = steps.filter(s => s.getBoundingClientRect().top < line).pop() || steps[0];
      if (!step.hasAttribute('aria-current')) show(step);
    };
    addEventListener('scroll', follow, { passive: true });
    addEventListener('resize', follow);
    show(steps[0]);
    follow();
  }

  // Questions open as you reach them; they stay open, and pressing one still closes it.
  const reached = new IntersectionObserver(entries => entries.forEach(e => {
    if (e.isIntersecting) { e.target.open = true; reached.unobserve(e.target); }
  }), { rootMargin: '0px 0px -80px 0px' });
  all('.faq details').forEach(el => reached.observe(el));

  // Copy the install lines.
  all('.copy').forEach(button => button.addEventListener('click', async () => {
    const label = 'Copy both lines';
    try {
      await navigator.clipboard.writeText(document.getElementById(button.dataset.from).textContent);
      button.textContent = 'Copied';
      button.classList.add('done');
    } catch { button.textContent = 'Select the lines and copy'; }
    setTimeout(() => { button.textContent = label; button.classList.remove('done'); }, 1800);
  }));
})();
