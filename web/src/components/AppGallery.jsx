import { useTranslation } from 'react-i18next';
import Reveal from './Reveal';
import homeShot from '../assets/screenshots/home.png';
import riskShot from '../assets/screenshots/risk.png';
import sightingsShot from '../assets/screenshots/sightings.png';
import uploadShot from '../assets/screenshots/upload.png';

export default function AppGallery() {
  const { t } = useTranslation();

  const shots = [
    { img: homeShot, name: t('gallery.home', 'Home'), sub: t('gallery.home_sub', 'Live swarm map') },
    { img: riskShot, name: t('gallery.risk', 'Risk'), sub: t('gallery.risk_sub', 'Your breakdown') },
    { img: sightingsShot, name: t('gallery.sightings', 'Sightings'), sub: t('gallery.sightings_sub', 'Near you') },
    { img: uploadShot, name: t('gallery.report', 'Report'), sub: t('gallery.report_sub', 'In seconds') },
  ];

  return (
    <section className="section section--dark grain" id="gallery">
      <div className="container">
        <div className="gallery-head">
          <div>
            <Reveal as="div" className="kicker">{t('gallery.kicker', 'The app')}</Reveal>
            <Reveal as="h2" className="display-lg" delay={0.05} style={{ marginTop: '1.2rem' }}>
              {t('gallery.heading', 'Quiet until it matters.')}
            </Reveal>
          </div>
          <Reveal as="p" className="lead" delay={0.1}>
            {t('gallery.sub', 'Designed for clarity in the field, surfacing only the next thing you need to know.')}
          </Reveal>
        </div>
      </div>

      <div className="container">
        <Reveal className="gallery-track" delay={0.1}>
          {shots.map((s) => (
            <div className="gallery-item" key={s.name}>
              <div className="screenshot">
                <img src={s.img} alt={`AcreScope · ${s.name}`} loading="lazy" />
              </div>
              <div className="gallery-cap"><b>{s.name}</b> · {s.sub}</div>
            </div>
          ))}
        </Reveal>
      </div>
    </section>
  );
}
