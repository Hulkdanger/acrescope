import { useState, useEffect, useCallback } from 'react';
import { Link, useLocation, useNavigate } from 'react-router-dom';
import { useTranslation } from 'react-i18next';
import LanguagePicker from './LanguagePicker';
import './Navbar.css';

const logo = '/logo.png';

export default function Navbar() {
  const { t } = useTranslation();
  const location = useLocation();
  const navigate = useNavigate();
  const [scrolled, setScrolled] = useState(false);
  const [menuOpen, setMenuOpen] = useState(false);

  const isHome = location.pathname === '/';

  useEffect(() => {
    const onScroll = () => setScrolled(window.scrollY > 40);
    onScroll();
    window.addEventListener('scroll', onScroll, { passive: true });
    return () => window.removeEventListener('scroll', onScroll);
  }, []);

  useEffect(() => {
    document.body.style.overflow = menuOpen ? 'hidden' : '';
    return () => { document.body.style.overflow = ''; };
  }, [menuOpen]);

  // Solid background when scrolled, when the menu is open, or when not on the dark-hero home page.
  const solid = scrolled || menuOpen || !isHome;

  const goToSection = useCallback((id) => (e) => {
    e.preventDefault();
    setMenuOpen(false);
    if (isHome) {
      document.getElementById(id)?.scrollIntoView({ behavior: 'smooth' });
    } else {
      navigate('/');
      setTimeout(() => document.getElementById(id)?.scrollIntoView({ behavior: 'smooth' }), 350);
    }
  }, [isHome, navigate]);

  const links = [
    { id: 'intelligence', label: t('nav.live_map', 'Live Map') },
    { id: 'risk', label: t('nav.risk_model', 'Risk Model') },
    { id: 'how', label: t('nav.how', 'How It Works') },
  ];

  return (
    <nav className={`nav${solid ? ' is-solid' : ''}`}>
      <div className="nav-inner">
        <Link to="/" className="nav-brand" onClick={() => setMenuOpen(false)}>
          <img src={logo} alt="" aria-hidden="true" />
          AcreScope
        </Link>

        <button
          className={`nav-toggle${menuOpen ? ' open' : ''}`}
          aria-label="Menu"
          aria-expanded={menuOpen}
          onClick={() => setMenuOpen((v) => !v)}
        >
          <span />
        </button>

        <div className={`nav-links${menuOpen ? ' open' : ''}`}>
          {links.map((l) => (
            <a key={l.id} href={`#${l.id}`} className="nav-link" onClick={goToSection(l.id)}>
              {l.label}
            </a>
          ))}
          <Link
            to="/upload"
            className={`nav-link${location.pathname === '/upload' ? ' active' : ''}`}
            onClick={() => setMenuOpen(false)}
          >
            {t('nav.report', 'Report a Sighting')}
          </Link>
          <Link
            to="/contact"
            className={`nav-link${location.pathname === '/contact' ? ' active' : ''}`}
            onClick={() => setMenuOpen(false)}
          >
            {t('nav.contact', 'Contact')}
          </Link>
          <a href="#download" className="nav-cta" onClick={goToSection('download')}>
            {t('nav.get_app', 'Get the App')}
          </a>
          <LanguagePicker />
        </div>
      </div>
    </nav>
  );
}
