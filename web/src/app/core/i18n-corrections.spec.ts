import de from '../../../public/i18n/de.json';
import en from '../../../public/i18n/en.json';

/** i18n-Parität der Korrektur-Oberfläche (#536, W4): alle Schlüssel in de und en, nicht leer, gleiche Platzhalter. */
describe('i18n Korrekturbuchungen (#536 W4)', () => {
  const KEYS = [
    'dialogTitle', 'dialogHint', 'noteLabel', 'errorAmount', 'errorNote', 'errorConcurrent', 'errorBeforeStart',
    'errorTooMany', 'errorDate', 'errorOffline', 'errorSave', 'booked', 'unchanged', 'modeChanged', 'listTitle',
    'listEmpty', 'listLoading', 'listError', 'retry', 'deleteAria', 'deleteTitle', 'deleteText', 'deleteConfirm',
    'deleted', 'alreadyDeleted', 'deleteError',
  ];
  const deC = (de.settings as Record<string, unknown>)['corrections'] as Record<string, string>;
  const enC = (en.settings as Record<string, unknown>)['corrections'] as Record<string, string>;
  const placeholders = (s: string) => (s.match(/\{\{\s*\w+\s*\}\}/g) ?? []).sort();

  it('de und en haben genau dieselben Schlüssel', () => {
    expect(Object.keys(deC).sort()).toEqual([...KEYS].sort());
    expect(Object.keys(enC).sort()).toEqual([...KEYS].sort());
  });

  it.each(KEYS)('%s: nicht leer, gleiche Platzhalter', key => {
    expect(deC[key].trim()).not.toBe('');
    expect(enC[key].trim()).not.toBe('');
    expect(placeholders(enC[key])).toEqual(placeholders(deC[key]));
  });
});
