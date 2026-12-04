import { useCallback } from 'react';
import { Link, useLocation, useNavigate } from 'react-router-dom';
import { useTranslation } from 'react-i18next';
import LanguagePicker from './LanguagePicker';

const logo = '/logo.png';
const APP_STORE = 'https://apps.apple.com/ca/app/acrescope/id6752820398';
const PLAY_STORE = 'https://play.google.com/store/apps/details?id=com.mycompany.locustapp';

export default function Footer() {
  const { t } = useTranslation();
  const location = useLocation();
  const navigate = useNavigate();

  const goToSection = useCallback((id) => (e) => {
    e.preventDefault();
    if (location.pathname === '/') {
      document.getElementById(id)?.scrollIntoView({ behavior: 'smooth' });
    } else {
      navigate('/');
      setTimeout(() => document.getElementById(id)?.scrollIntoView({ behavior: 'smooth' }), 350);
    }
  }, [location.pathname, navigate]);

  return (
    <footer className="footer">
      <div className="container">
        <div className="footer-top">
          <div className="footer-brand">
            <Link to="/" className="nav-brand">
              <img src={logo} alt="" aria-hidden="true" />
              AcreScope
            </Link>
            <p>{t('footer.tagline', 'Real-time desert locust intelligence for the people who feed the world.')}</p>
          </div>

          <div className="footer-col">
            <h5>{t('footer.explore', 'Explore')}</h5>
            <a href="#intelligence" onClick={goToSection('intelligence')}>{t('nav.live_map', 'Live Map')}</a>
            <a href="#risk" onClick={goToSection('risk')}>{t('nav.risk_model', 'Risk Model')}</a>
            <a href="#how" onClick={goToSection('how')}>{t('nav.how', 'How It Works')}</a>
            <a href="#gallery" onClick={goToSection('gallery')}>{t('footer.the_app', 'The App')}</a>
          </div>

          <div className="footer-col">
            <h5>{t('footer.use', 'Use AcreScope')}</h5>
            <Link to="/upload">{t('nav.report', 'Report a Sighting')}</Link>
            <Link to="/about">{t('footer.about', 'About Us')}</Link>
            <Link to="/contact">{t('footer.contact', 'Contact')}</Link>
            <a href={APP_STORE} target="_blank" rel="noopener noreferrer">{t('footer.appstore', 'App Store')}</a>
            <a href={PLAY_STORE} target="_blank" rel="noopener noreferrer">{t('footer.playstore', 'Google Play')}</a>
          </div>
        </div>

        <p className="footer-note">
          {t('footer.disclaimer', 'Environmental data from NASA; locust observations from the FAO. AcreScope is an independent project and is not affiliated with, or endorsed by, NASA, USGS, the FAO or Google.')}
        </p>

        <div className="footer-bottom">
          <span>© {new Date().getFullYear()} AcreScope. {t('footer.rights', 'All rights reserved.')}</span>
          <span>
            {t('footer.credit', 'Photography: Unsplash · desert locust photos by Adam Matan')}{' '}
            <a href="https://creativecommons.org/licenses/by-sa/3.0/" target="_blank" rel="noopener noreferrer">CC BY-SA 3.0</a>
          </span>
          <LanguagePicker />
        </div>
      </div>
    </footer>
  );
}
