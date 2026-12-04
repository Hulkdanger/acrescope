import { useState, useEffect } from 'react';
import { useTranslation } from 'react-i18next';
import { collection, query, orderBy, limit, getDocs } from 'firebase/firestore';
import { db } from '../firebase';
import Reveal from './Reveal';
import LocationPicker from './LocationPicker';
import RiskGraph from './RiskGraph';

// Sensible fallback if no tile is available (kept so the panel is never blank).
const FALLBACK_LOCATION = { lat: -1.2921, lng: 36.8219, name: 'Nairobi, Kenya' };

export default function RiskModel() {
  const { t } = useTranslation();
  // Default to a location that actually has a risk tile, so the breakdown is
  // populated on first load rather than showing an empty (no-coverage) radar.
  const [location, setLocation] = useState(null);

  useEffect(() => {
    let cancelled = false;

    (async () => {
      try {
        const col = collection(db, 'riskTiles');
        let qs = await getDocs(query(col, orderBy('timestamp', 'desc'), limit(1)));
        // Some tiles may lack a timestamp field (excluded from orderBy) — fall back to any tile.
        if (qs.empty) qs = await getDocs(query(col, limit(1)));
        if (qs.empty) throw new Error('no tiles');

        const docSnap = qs.docs[0];
        const d = docSnap.data();
        // Tiles are keyed "lat_lng" (0.25° grid); prefer fields, fall back to the id.
        let lat = typeof d.lat === 'number' ? d.lat : NaN;
        let lng = typeof d.lng === 'number' ? d.lng : NaN;
        if (Number.isNaN(lat) || Number.isNaN(lng)) {
          const [latS, lngS] = docSnap.id.split('_');
          lat = parseFloat(latS);
          lng = parseFloat(lngS);
        }
        if (Number.isNaN(lat) || Number.isNaN(lng)) throw new Error('bad tile coords');

        // Friendly label via reverse geocode; degrade to coordinates.
        let name = `${lat.toFixed(2)}°, ${lng.toFixed(2)}°`;
        try {
          const res = await fetch(`https://nominatim.openstreetmap.org/reverse?lat=${lat}&lon=${lng}&format=json`);
          const j = await res.json();
          name = j.address?.city || j.address?.town || j.address?.county || j.address?.state || j.address?.country || name;
        } catch { /* keep coordinate label */ }

        if (!cancelled) setLocation({ lat, lng, name });
      } catch {
        if (!cancelled) setLocation(FALLBACK_LOCATION);
      }
    })();

    return () => { cancelled = true; };
  }, []);

  const factors = [
    { name: t('home.risk_precipitation', 'Precipitation'), src: 'NASA GPM' },
    { name: t('home.risk_soil_moisture', 'Soil Moisture'), src: 'NASA GLDAS' },
    { name: t('home.risk_vegetation', 'Vegetation (NDVI)'), src: 'MODIS MOD13' },
    { name: t('home.risk_temperature', 'Temperature (LST)'), src: 'MODIS MOD11' },
    { name: t('home.risk_wind_speed', 'Wind Speed'), src: 'GLDAS' },
    { name: t('home.risk_wind_direction', 'Wind Direction'), src: 'GLDAS' },
  ];

  const sources = [
    { b: 'NASA', t: 'GPM IMERG' },
    { b: 'NASA', t: 'GLDAS NOAH' },
    { b: 'NASA', t: 'MODIS' },
    { b: 'FAO', t: 'RAMSES' },
    { b: 'Google', t: 'Earth Engine' },
  ];

  return (
    <section className="section" id="risk">
      <div className="container">
        <div className="section-head section-head--center">
          <Reveal as="div" className="kicker kicker--center">{t('risk.kicker', 'The risk model')}</Reveal>
          <Reveal as="h2" className="display-lg" delay={0.05}>
            {t('home.advanced_risk_analytics_title', 'A six-point read on your land.')}
          </Reveal>
          <Reveal as="p" className="lead" delay={0.1} style={{ marginInline: 'auto' }}>
            {t('risk.sub', 'Pick anywhere on earth and see the same environmental signals AcreScope weighs to estimate locust risk, pulled live from satellite data.')}
          </Reveal>
        </div>

        <Reveal style={{ maxWidth: '520px', margin: '0 auto' }} delay={0.1}>
          <LocationPicker location={location} onLocationSelect={setLocation} />
        </Reveal>

        <div className="risk-instrument">
          <Reveal className="panel">
            <RiskGraph location={location} />
          </Reveal>

          <Reveal delay={0.1}>
            <ul className="factor-list">
              {factors.map((f) => (
                <li key={f.name}>
                  <span className="name">{f.name}</span>
                  <span className="src">{f.src}</span>
                </li>
              ))}
            </ul>

          </Reveal>
        </div>

        <Reveal className="data-sources" delay={0.1}>
          <div className="lab">{t('risk.sources', 'Built on open scientific data')}*</div>
          <div className="source-row">
            {sources.map((s, i) => (
              <span className="source-tag" key={i}><b>{s.b}</b> {s.t}</span>
            ))}
          </div>
        </Reveal>
      </div>
    </section>
  );
}
