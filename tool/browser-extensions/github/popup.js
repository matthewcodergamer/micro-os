// GitHub panel for Misty OS: search, quick links, and tools for the
// repository in the current tab. Needs only activeTab (to read the URL of the
// tab the panel was opened on) and clipboardWrite.
'use strict';

function openTab(url) {
  chrome.tabs.create({ url });
  window.close();
}

document.getElementById('search').addEventListener('submit', (event) => {
  event.preventDefault();
  const query = document.getElementById('query').value.trim();
  if (!query) return;
  const scope = document.getElementById('scope').value;
  openTab(`https://github.com/search?q=${encodeURIComponent(query)}&type=${scope}`);
});

for (const link of document.querySelectorAll('[data-url]')) {
  link.addEventListener('click', () => openTab(link.dataset.url));
}

// Top-level github.com paths that are not owner/repository pages.
const RESERVED = new Set([
  'about', 'codespaces', 'collections', 'contact', 'dashboard', 'enterprise',
  'explore', 'features', 'issues', 'login', 'marketplace', 'new', 'notifications',
  'orgs', 'organizations', 'pricing', 'pulls', 'search', 'settings', 'sponsors',
  'stars', 'topics', 'trending',
]);

function repoFromUrl(raw) {
  let url;
  try {
    url = new URL(raw);
  } catch (_) {
    return null;
  }
  if (url.hostname !== 'github.com') return null;
  const [owner, repo] = url.pathname.split('/').filter(Boolean);
  if (!owner || !repo || RESERVED.has(owner.toLowerCase())) return null;
  return { owner, repo: repo.replace(/\.git$/, '') };
}

chrome.tabs.query({ active: true, currentWindow: true }, ([tab]) => {
  const found = tab && tab.url ? repoFromUrl(tab.url) : null;
  if (!found) return;
  const base = `https://github.com/${found.owner}/${found.repo}`;
  document.getElementById('repo').hidden = false;
  document.getElementById('repo-name').textContent = `${found.owner}/${found.repo}`;

  for (const chip of document.querySelectorAll('[data-repo-path]')) {
    chip.addEventListener('click', () => openTab(base + chip.dataset.repoPath));
  }
  document.getElementById('dev').addEventListener('click', () =>
    openTab(`https://github.dev/${found.owner}/${found.repo}`));

  const button = document.getElementById('clone');
  button.addEventListener('click', async () => {
    const command = `git clone ${base}.git`;
    try {
      await navigator.clipboard.writeText(command);
      button.textContent = 'Copied';
      document.getElementById('clone-hint').textContent = command;
    } catch (_) {
      document.getElementById('clone-hint').textContent = `Copy this: ${command}`;
    }
  });
});
