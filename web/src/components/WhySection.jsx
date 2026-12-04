import { useTranslation } from 'react-i18next';
import Reveal from './Reveal';

const icons = {
  free: <path d="M12 1v22M17 5H9.5a3.5 3.5 0 0 0 0 7h5a3.5 3.5 0 0 1 0 7H6" />,
  shield: <path d="M12 3l7 3v5c0 4.5-3 8-7 10-4-2-7-5.5-7-10V6l7-3z" />,
  eye: <><path d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7-10-7-10-7z" /><circle cx="12" cy="12" r="3" /></>,
  globe: <><circle cx="12" cy="12" r="9" /><path d="M3 12h18M12 3a15 15 0 0 1 0 18 15 15 0 0 1 0-18z" /></>,
  satellite: <><path d="M4 14l6 6M9 9l6 6" /><rect x="2.5" y="9.5" width="5" height="5" transform="rotate(45 5 12)" /><path d="M16 8a4 4 0 0 1 0 8" /></>,
  bolt: <path d="M13 2L4 14h7l-1 8 9-12h-7l1-8z" />,
};

function Icon({ name }) {
  return (
    <span className="why-icon">
      <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round">
        {icons[name]}
      </svg>
    </span>
  );
}

export default function WhySection() {
  const { t } = useTranslation();

  const items = [
    { i: 'free', h: t('why.free_h', 'Free, no sign-up'), p: t('why.free_p', 'Install and use it immediately. No account, no paywall, and no friction.') },
    { i: 'eye', h: t('why.ads_h', 'No ads, ever'), p: t('why.ads_p', 'We don’t sell your data or rent your attention. The product is the warning, not you.') },
    { i: 'shield', h: t('why.privacy_h', 'Privacy by default'), p: t('why.privacy_p', 'Reports are pseudonymous, tied to an install, never your name. You stay in control of location.') },
    { i: 'globe', h: t('why.lang_h', 'Four languages'), p: t('why.lang_p', 'English, Français, Kiswahili and العربية. Built for the regions that face locusts first.') },
    { i: 'satellite', h: t('why.science_h', 'Credible Data'), p: t('why.science_p', 'Risk is grounded in NASA earth-observation data and the FAO’s official locust record. AcreScope is an independent project, not affiliated with NASA or the FAO.') },
    { i: 'bolt', h: t('why.offline_h', 'Ready offline'), p: t('why.offline_p', 'Cached tiles and local storage keep the essentials working where connectivity doesn’t.') },
  ];

  return (
    <section className="section section--alt" id="why">
      <div className="container">
        <div className="section-head">
          <Reveal as="div" className="kicker">{t('why.kicker', 'Why AcreScope')}</Reveal>
          <Reveal as="h2" className="display-lg" delay={0.05}>
            {t('why.heading', 'Serious tooling, without the catch.')}
          </Reveal>
        </div>

        <div className="why-grid">
          {items.map((it, idx) => (
            <Reveal className="why-item" key={it.i} delay={(idx % 3) * 0.07}>
              <Icon name={it.i} />
              <h4>{it.h}</h4>
              <p>{it.p}</p>
            </Reveal>
          ))}
        </div>
      </div>
    </section>
  );
}
