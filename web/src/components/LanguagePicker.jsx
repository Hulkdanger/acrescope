import { useState, useEffect, useRef } from 'react';
import { useTranslation } from 'react-i18next';
import './LanguagePicker.css';

const LANGUAGES = [
  { code: 'en', label: 'English', short: 'EN' },
  { code: 'fr', label: 'Français', short: 'FR' },
  { code: 'sw', label: 'Kiswahili', short: 'SW' },
  { code: 'ar', label: 'العربية', short: 'AR' },
];

export default function LanguagePicker() {
  const { i18n } = useTranslation();
  const [isOpen, setIsOpen] = useState(false);
  const ref = useRef(null);

  useEffect(() => {
    const onClick = (e) => {
      if (ref.current && !ref.current.contains(e.target)) setIsOpen(false);
    };
    document.addEventListener('mousedown', onClick);
    return () => document.removeEventListener('mousedown', onClick);
  }, []);

  // Keep the document direction/lang in sync with the active language.
  useEffect(() => {
    const root = document.documentElement;
    root.setAttribute('dir', i18n.language === 'ar' ? 'rtl' : 'ltr');
    root.setAttribute('lang', i18n.language || 'en');
  }, [i18n.language]);

  const current = LANGUAGES.find((l) => l.code === i18n.language) || LANGUAGES[0];

  const changeLanguage = (code) => {
    i18n.changeLanguage(code);
    setIsOpen(false);
  };

  return (
    <div className="lang" ref={ref}>
      <button className="lang-btn" onClick={() => setIsOpen((v) => !v)} aria-label="Select language">
        <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
          <circle cx="12" cy="12" r="10" />
          <line x1="2" y1="12" x2="22" y2="12" />
          <path d="M12 2a15.3 15.3 0 0 1 4 10 15.3 15.3 0 0 1-4 10 15.3 15.3 0 0 1-4-10 15.3 15.3 0 0 1 4-10z" />
        </svg>
        {current.short}
      </button>

      {isOpen && (
        <div className="lang-menu">
          {LANGUAGES.map((l) => (
            <button
              key={l.code}
              className={`lang-item${i18n.language === l.code ? ' active' : ''}`}
              onClick={() => changeLanguage(l.code)}
            >
              {l.label}
            </button>
          ))}
        </div>
      )}
    </div>
  );
}
