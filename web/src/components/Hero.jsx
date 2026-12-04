import { useRef } from 'react';
import { motion, useScroll, useTransform, useReducedMotion } from 'motion/react';
import { useTranslation, Trans } from 'react-i18next';
import appStoreBadge from '../assets/app-store-badge.svg';
import googlePlayBadge from '../assets/google-play-badge.svg';
import heroPhoto from '../assets/photos/field-aerial-wide.jpg';
import './Hero.css';

const MAP_MARKERS = [
  { x: '22%', y: '34%', c: 'green' },
  { x: '46%', y: '58%', c: 'amber' },
  { x: '63%', y: '30%', c: 'red' },
  { x: '74%', y: '66%', c: 'red' },
];

export default function Hero() {
  const { t } = useTranslation();
  const reduce = useReducedMotion();
  const ref = useRef(null);
  const { scrollYProgress } = useScroll({ target: ref, offset: ['start start', 'end start'] });
  const monitorY = useTransform(scrollYProgress, [0, 1], [0, reduce ? 0 : -70]);
  const photoY = useTransform(scrollYProgress, [0, 1], [0, reduce ? 0 : 80]);

  const container = {
    hidden: {},
    show: { transition: { staggerChildren: 0.11, delayChildren: 0.12 } },
  };
  const item = {
    hidden: { opacity: 0, y: reduce ? 0 : 26 },
    show: { opacity: 1, y: 0, transition: { duration: 0.9, ease: [0.16, 1, 0.3, 1] } },
  };

  return (
    <header className="hero grain" ref={ref}>
      <motion.div className="hero-photo" style={{ y: photoY, backgroundImage: `url(${heroPhoto})` }} />
      <div className="hero-dots" />
      <div className="hero-scrim" />

      <div className="hero-inner">
        <motion.div className="hero-copy" variants={container} initial="hidden" animate="show">
          <motion.div variants={item} className="kicker">
            {t('hero.kicker', 'Desert Locust Intelligence')} · {t('hero.live', 'Live')}
          </motion.div>

          <motion.h1 variants={item} className="display-xl">
            <Trans i18nKey="hero.title" defaults="Know when<br/>swarms get <em>close.</em>" components={{ br: <br />, em: <em /> }} />
          </motion.h1>

          <motion.p variants={item} className="hero-lead">
            {t('hero.subtitle', 'AcreScope maps locust swarms in real time and reads the environment around your fields, so you can act before they arrive.')}
          </motion.p>

          <motion.div variants={item} className="hero-actions">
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
          </motion.div>

          <motion.div variants={item} className="hero-meta">
            <span><strong>Free</strong> · {t('hero.no_signup', 'no sign-up')}</span>
            <span className="sep" />
            <span><strong>4</strong> {t('hero.languages', 'languages')}</span>
          </motion.div>
        </motion.div>

        <motion.div
          className="monitor"
          style={{ y: monitorY }}
          initial={{ opacity: 0, y: reduce ? 0 : 40 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 1, delay: 0.5, ease: [0.16, 1, 0.3, 1] }}
        >
          <div className="monitor-head">
            <span className="label"><span className="live-dot" />{t('hero.monitor', 'Live monitor')}</span>
            <span className="tag">RAMSES · {new Date().getUTCFullYear()}</span>
          </div>

          <div className="monitor-map" aria-hidden="true">
            {MAP_MARKERS.map((m, i) => (
              <span key={i} className={`hero-marker ${m.c}`} style={{ left: m.x, top: m.y }} />
            ))}
          </div>

          <div className="monitor-rows">
            <div className="monitor-row">
              <span className="k">{t('hero.nearest', 'Nearest sighting')}</span>
              <span className="v"><b>42</b><span>km · Tindouf, DZ</span></span>
            </div>
            <div className="monitor-row">
              <span className="k">{t('hero.combined_risk', 'Combined risk')}</span>
              <span className="v">
                <b>11%</b>
                <span className="risk-pill low">{t('hero.low', 'Low')}</span>
              </span>
            </div>
          </div>
        </motion.div>
      </div>

      <div className="scroll-cue" aria-hidden="true">
        {t('hero.scroll', 'Scroll')}
        <span className="line" />
      </div>
    </header>
  );
}
