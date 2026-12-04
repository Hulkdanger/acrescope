import { useTranslation } from 'react-i18next';
import Reveal from './Reveal';
import './HowItWorks.css';

const StepIcon = ({ d }) => (
  <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round">
    {d}
  </svg>
);

export default function HowItWorks() {
  const { t } = useTranslation();

  const steps = [
    {
      n: '01',
      title: t('how.collect_title', 'Data comes in'),
      desc: t('how.collect_desc', 'FAO field teams and the community report sightings, while satellites stream the environmental conditions around them. AcreScope is not affiliated with the FAO.'),
      icon: <StepIcon d={<path d="M12 18h.01M8 21h8a2 2 0 0 0 2-2V5a2 2 0 0 0-2-2H8a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2z" />} />,
    },
    {
      n: '02',
      title: t('how.analyze_title', 'The model reads it'),
      desc: t('how.analyze_desc', 'AcreScope weighs environmental signals against swarm proximity and global weather to estimate where risk is building.'),
      icon: <StepIcon d={<path d="M9 3v2m6-2v2M9 19v2m6-2v2M5 9H3m2 6H3m18-6h-2m2 6h-2M7 19h10a2 2 0 0 0 2-2V7a2 2 0 0 0-2-2H7a2 2 0 0 0-2 2v10a2 2 0 0 0 2 2zM9 9h6v6H9V9z" />} />,
    },
    {
      n: '03',
      title: t('how.alert_title', 'You get the warning'),
      desc: t('how.alert_desc', 'When a swarm enters range of your fields, AcreScope tells you, early enough to do something about it.'),
      icon: <StepIcon d={<path d="M15 17h5l-1.405-1.405A2.032 2.032 0 0 1 18 14.158V11a6 6 0 0 0-4-5.659V5a2 2 0 1 0-4 0v.341C7.67 6.165 6 8.388 6 11v3.159c0 .538-.214 1.055-.595 1.436L4 17h5m6 0v1a3 3 0 1 1-6 0v-1m6 0H9" />} />,
    },
  ];

  return (
    <section className="section how" id="how">
      <div className="container">
        <div className="section-head">
          <Reveal as="div" className="kicker">{t('how.kicker', 'How it works')}</Reveal>
          <Reveal as="h2" className="display-lg" delay={0.05}>
            {t('how.heading', 'From a sighting to a warning.')}
          </Reveal>
        </div>

        <div className="how-steps">
          {steps.map((s, i) => (
            <Reveal className="how-step" key={s.n} delay={i * 0.1}>
              <div className="how-step-top">
                <span className="how-num">{s.n}</span>
                <span className="how-icon">{s.icon}</span>
              </div>
              <h3>{s.title}</h3>
              <p>{s.desc}</p>
            </Reveal>
          ))}
        </div>
      </div>
    </section>
  );
}
