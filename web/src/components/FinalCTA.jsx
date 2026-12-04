import { useTranslation } from 'react-i18next';
import Reveal from './Reveal';
import appStoreBadge from '../assets/app-store-badge.svg';
import googlePlayBadge from '../assets/google-play-badge.svg';
import ctaPhoto from '../assets/photos/field-green.jpg';

export default function FinalCTA() {
  const { t } = useTranslation();

  return (
    <section className="section section--dark final-cta grain" id="download">
      <div className="cta-photo" style={{ backgroundImage: `url(${ctaPhoto})` }} />
      <div className="container">
        <div className="inner">
          <Reveal as="div" className="kicker kicker--center" style={{ justifyContent: 'center', marginBottom: '1.6rem' }}>
            {t('cta.kicker', 'Get the app')}
          </Reveal>
          <Reveal as="h2" className="display-xl" delay={0.05}>
            {t('cta.heading', 'Protect what you grow.')}
          </Reveal>
          <Reveal as="p" delay={0.1}>
            {t('cta.sub', 'Join the early-warning network that watches the sky so you can watch your fields. Free on iPhone and Android today.')}
          </Reveal>
          <Reveal className="store-row" delay={0.15}>
            <a
              href="https://apps.apple.com/ca/app/acrescope/id6752820398"
              target="_blank"
              rel="noopener noreferrer"
              className="store-badge"
            >
              <img src={appStoreBadge} alt="Download on the App Store" />
            </a>
            <a
              href="https://play.google.com/store/apps/details?id=com.mycompany.locustapp"
              target="_blank"
              rel="noopener noreferrer"
              className="store-badge"
            >
              <img src={googlePlayBadge} alt="Get it on Google Play" />
            </a>
          </Reveal>
        </div>
      </div>
    </section>
  );
}
