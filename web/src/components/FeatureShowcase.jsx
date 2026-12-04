import { useTranslation } from 'react-i18next';
import Reveal from './Reveal';
import riskShot from '../assets/screenshots/risk.png';
import sightingsShot from '../assets/screenshots/sightings.png';
import uploadShot from '../assets/screenshots/upload.png';

const Check = () => (
  <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round">
    <path d="M20 6 9 17l-5-5" />
  </svg>
);

export default function FeatureShowcase() {
  const { t } = useTranslation();

  const features = [
    {
      num: '01',
      img: riskShot,
      alt: 'AcreScope risk breakdown screen',
      title: t('feat.risk_title', 'Read the risk before it reads your fields'),
      body: t('feat.risk_body', 'A combined risk score blends environmental signals with how close swarms actually are, so a number means something you can act on.'),
      points: [
        t('feat.risk_p1', 'Precipitation, soil moisture, vegetation & temperature'),
        t('feat.risk_p2', 'Calibrated to the risk level you choose to act on'),
        t('feat.risk_p3', 'Low / Moderate / High / Critical at a glance'),
      ],
    },
    {
      num: '02',
      img: sightingsShot,
      alt: 'AcreScope sightings list screen',
      reverse: true,
      title: t('feat.track_title', 'Every sighting, near you, as it lands'),
      body: t('feat.track_body', 'Browse confirmed reports from official sources and the field community on one live map, sorted by distance, dated, and labelled by behaviour.'),
      points: [
        t('feat.track_p1', 'Official FAO observations + community reports'),
        t('feat.track_p2', 'Filter by recency, distance and risk level'),
        t('feat.track_p3', 'Nearest sighting, always one tap away'),
      ],
    },
    {
      num: '03',
      img: uploadShot,
      alt: 'AcreScope report a sighting screen',
      title: t('feat.report_title', 'Warn your neighbours in seconds'),
      body: t('feat.report_body', 'Spot a swarm? File a report with location, behaviour and maturity, and the early-warning network sees it within seconds.'),
      points: [
        t('feat.report_p1', 'Pseudonymous, private by default'),
        t('feat.report_p2', 'Pin a location or use your current position'),
        t('feat.report_p3', 'Reviewed before it reaches the community'),
      ],
    },
  ];

  return (
    <section className="section" id="features">
      <div className="container">
        <Reveal as="p" className="section-footnote">
          {t('feat.affiliation_note', '* AcreScope is an independent project and is not affiliated with the FAO, NASA, or Google Earth Engine.')}
        </Reveal>
        <div className="section-head">
          <Reveal as="div" className="kicker">{t('feat.kicker', 'What you get')}</Reveal>
          <Reveal as="h2" className="display-lg" delay={0.05}>
            {t('feat.heading', 'Built for the people who feed the world.')}
          </Reveal>
        </div>

        {features.map((f) => (
          <div className={`feature-row${f.reverse ? ' reverse' : ''}`} key={f.num}>
            <Reveal className="feature-media">
              <div className="screenshot">
                <img src={f.img} alt={f.alt} loading="lazy" />
              </div>
            </Reveal>
            <Reveal className="feature-text" delay={0.1}>
              <span className="feature-num">{f.num}</span>
              <h3 className="display-md">{f.title}</h3>
              <p>{f.body}</p>
              <ul className="feature-list">
                {f.points.map((p, i) => (
                  <li key={i}><Check />{p}</li>
                ))}
              </ul>
            </Reveal>
          </div>
        ))}
      </div>
    </section>
  );
}
