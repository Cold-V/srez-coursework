document.querySelectorAll('#changelist-form .results').forEach(results => {
  results.tabIndex = 0;
  results.setAttribute('role', 'region');
  results.setAttribute('aria-label', 'Результаты списка');
});
