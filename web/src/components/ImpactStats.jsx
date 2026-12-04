import { useEffect, useState, useRef } from 'react';
import { useTranslation } from 'react-i18next';
import { doc, onSnapshot } from 'firebase/firestore';
import { db } from '../firebase';
import './ImpactStats.css';

function useCountUp(end, duration = 2200) {
  const [count, setCount] = useState(0);
  const [started, setStarted] = useState(false);
  const ref = useRef(null);

  useEffect(() => {
    const observer = new IntersectionObserver(
      (entries) => { if (entries[0].isIntersecting) setStarted(true); },
      { threshold: 0.3 }
    );
    if (ref.current) observer.observe(ref.current);
    return () => observer.disconnect();
  }, []);

  useEffect(() => {
    if (!started) return;
    let start = null;
    const step = (ts) => {
      if (!start) start = ts;
      const p = Math.min((ts - start) / duration, 1);
      const eased = p === 1 ? 1 : 1 - Math.pow(2, -10 * p);
      setCount(Math.floor(eased * end));
      if (p < 1) window.requestAnimationFrame(step);
      else setCount(end);
    };
    window.requestAnimationFrame(step);
  }, [started, end, duration]);

  return { count, ref };
}

function Stat({ value, suffix, label, duration }) {
  const { count, ref } = useCountUp(value, duration);
  return (
    <div className="stat" ref={ref}>
      <div className="stat-value">{count.toLocaleString()}<span className="stat-suffix">{suffix}</span></div>
      <div className="stat-label">{label}</div>
    </div>
  );
}

export default function ImpactStats() {
  const { t } = useTranslation();
  const [sightings, setSightings] = useState(0);
  const [regions, setRegions] = useState(0);

  useEffect(() => {
    // Live subscription to the metadata/impactStats doc maintained by the
    // trackImpactStatsOnCreate Cloud Function (functions/src/index.ts).
    const unsub = onSnapshot(
      doc(db, 'metadata/impactStats'),
      (snap) => {
        if (!snap.exists()) return;
        const data = snap.data();
        if (typeof data.totalPositiveSightings === 'number') setSightings(data.totalPositiveSightings);
        if (Array.isArray(data.monitoredRegions)) setRegions(data.monitoredRegions.length);
      },
      (err) => console.error('Error subscribing to impact stats:', err)
    );
    return () => unsub();
  }, []);

  const stats = [
    { value: sightings, suffix: '+', label: t('stats.sightings', 'Sightings tracked'), duration: 2400 },
    { value: regions, suffix: '', label: t('stats.regions', 'Regions monitored'), duration: 2000 },
    { value: 85, suffix: '%', label: t('stats.accuracy', 'Model accuracy'), duration: 2200 },
    { value: 4, suffix: '', label: t('stats.languages', 'Languages supported'), duration: 1600 },
  ];

  return (
    <section className="section impact" aria-label={t('stats.kicker', 'By the numbers')}>
      <div className="container">
        <div className="impact-grid">
          {stats.map((s, i) => (
            <Stat key={i} {...s} />
          ))}
        </div>
      </div>
    </section>
  );
}
