import { useTranslation } from 'react-i18next';
import Reveal from './Reveal';
import swarm from '../assets/photos/locust-swarm.jpg';
import macro from '../assets/photos/locust-macro.jpg';

export default function ThreatSection() {
  const { t } = useTranslation();

  const stats = [
    { v: '40M', l: t('threat.stat_density', 'locusts in a single km² of swarm') },
    { v: '150 km', l: t('threat.stat_travel', 'a swarm can travel in a day') },
    { v: '35,000', l: t('threat.stat_food', "people's daily food eaten per km²") },
  ];

  return (
    <section className="section section--alt" id="threat">
      <div className="container">
        <div className="threat-grid">
          <Reveal className="threat-figure">
            <img className="main" src={swarm} alt="A desert locust swarm rising over scrubland" />
            <img className="macro" src={macro} alt="Close-up of a desert locust" />
            <span className="credit">{t('threat.credit', 'Photos: Adam Matan / Wikimedia Commons · CC BY-SA 3.0 (cropped)')}</span>
          </Reveal>

          <div className="threat-copy">
            <Reveal as="div" className="kicker" style={{ marginBottom: '1.6rem' }}>
              {t('threat.kicker', 'The threat')}
            </Reveal>
            <Reveal as="p" className="pull-quote" delay={0.05}>
              {t('threat.quote', 'Desert locusts are the oldest migratory pest in the world, and the fastest to turn a harvest into nothing.')}
            </Reveal>
            <Reveal as="p" delay={0.1}>
              {t('threat.body', 'When rains and warmth align, solitary insects gather, breed, and form swarms that darken the sky. They cross borders in hours and strip fields in minutes, threatening the food security of one in ten people on earth.')}
            </Reveal>

            <Reveal className="threat-stats" delay={0.15}>
              {stats.map((s) => (
                <div className="threat-stat" key={s.v}>
                  <b>{s.v}</b>
                  <span>{s.l}</span>
                </div>
              ))}
            </Reveal>
          </div>
        </div>
      </div>
    </section>
  );
}
