import { useTranslation } from 'react-i18next';
import { useSEO } from '../useSEO';

export default function Contact() {
  const { t } = useTranslation();
  useSEO({
    title: 'Contact AcreScope',
    description: 'Get in touch with the AcreScope team about desert locust monitoring, partnerships, data access, or support.',
    path: '/contact',
  });

  return (
    <div className="page">
      <div className="container">
        <div className="page-head">
          <div className="kicker">{t('contact.kicker', 'Say hello')}</div>
          <h1 className="display-lg">{t('contact.title')}</h1>
          <p>{t('contact.subtitle')}</p>
        </div>

        <div className="contact-grid">
          <div className="contact-card">
            <div className="lab">{t('contact.email_label', 'Email')}</div>
            <a className="email" href="mailto:AcreScopeApp@gmail.com">AcreScopeApp@gmail.com</a>
            <p style={{ color: 'var(--sage)', marginTop: '1rem', fontSize: '0.95rem' }}>
              {t('contact.email_note', 'Questions, feedback, partnerships or support. We read every message.')}
            </p>

            <div className="founder">
              <div className="founder-avatar" aria-hidden="true">YD</div>
              <div>
                <h3>Yuvraj Dhamija</h3>
                <div className="role">{t('contact.founder_title')}</div>
              </div>
            </div>
          </div>

          <div className="contact-card">
            <div className="lab">{t('contact.about_label', 'About')}</div>
            <p style={{ color: 'var(--sage)', fontSize: '0.98rem' }}>
              {t('contact.founder_bio')}
            </p>
          </div>
        </div>

        <p className="contact-disclaimer">
          {t('contact.disclaimer', 'AcreScope draws on locust observation data from the Food and Agriculture Organization of the United Nations (FAO) and environmental data from NASA, processed through Google Earth Engine. We are deeply grateful for this open data, which makes early warning possible. AcreScope is an independent project: it is not affiliated with, endorsed by, or sponsored by the FAO, NASA, the U.S. Geological Survey, or Google. Any analysis, risk estimates, and opinions presented in the app and on this site are our own. For full citations and disclaimers, see the About Us page.')}
        </p>
      </div>
    </div>
  );
}
