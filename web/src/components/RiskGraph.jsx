import { useState, useEffect } from 'react';
import { Radar, RadarChart, PolarGrid, PolarAngleAxis, PolarRadiusAxis, ResponsiveContainer, Tooltip } from 'recharts';
import { useTranslation } from 'react-i18next';
import { db } from '../firebase';
import { collection, query, where, getDocs, doc, getDoc } from 'firebase/firestore';
import './RiskGraph.css';

const RiskGraph = ({ location }) => {
  const { t } = useTranslation();
  // Zeroed baseline so the labelled radar always renders, even before/without data.
  const emptyData = [
    { subject: t('home.risk_precipitation', 'Precipitation'), A: 0, fullMark: 100 },
    { subject: t('home.risk_soil_moisture', 'Soil Moisture'), A: 0, fullMark: 100 },
    { subject: t('home.risk_vegetation', 'Vegetation (NDVI)'), A: 0, fullMark: 100 },
    { subject: t('home.risk_temperature', 'Temperature (LST)'), A: 0, fullMark: 100 },
    { subject: t('home.risk_wind_speed', 'Wind Speed'), A: 0, fullMark: 100 },
    { subject: t('home.risk_wind_direction', 'Wind Direction'), A: 0, fullMark: 100 },
  ];
  const [data, setData] = useState(emptyData);
  const [isLoading, setIsLoading] = useState(true);
  const [hasTile, setHasTile] = useState(true);

  useEffect(() => {
    let isMounted = true;

    async function fetchRiskData() {
      if (!location) return;
      setIsLoading(true);
      setHasTile(true);

      try {
        const userLat = location.lat;
        const userLon = location.lng;

        const tileLat = Math.round(userLat / 0.25) * 0.25;
        const tileLng = Math.round(userLon / 0.25) * 0.25;
        const docId = `${tileLat.toFixed(2)}_${tileLng.toFixed(2)}`;

        const col = collection(db, 'riskTiles');
        let tileData = null;

        // Try exact tile first
        const exactSnap = await getDoc(doc(col, docId));
        if (exactSnap.exists()) {
          tileData = exactSnap.data();
        } else {
          // Fallback bounded query
          const q = query(
            col,
            where('lat', '>=', userLat - 0.5),
            where('lat', '<=', userLat + 0.5)
          );
          const qs = await getDocs(q);
          if (!qs.empty) {
            let bestDist = Infinity;
            qs.forEach((d) => {
              const data = d.data();
              const lat = data.lat || 0.0;
              const lng = data.lng || 0.0;
              const dist = Math.pow(lat - userLat, 2) + Math.pow(lng - userLon, 2);
              if (dist < bestDist) {
                bestDist = dist;
                tileData = data;
              }
            });
          }
        }

        if (!isMounted) return;

        setHasTile(!!(tileData && tileData.features));

        let precipRaw = 0, moistureRaw = 0, ndviRaw = 0, lstRaw = 0, windURaw = 0, windVRaw = 0;

        if (tileData && tileData.features) {
          const f = tileData.features;
          precipRaw = f.precip || 0;
          moistureRaw = f.soil_moisture || 0;
          ndviRaw = f.ndvi || 0;
          lstRaw = f.lst || 0;
          windURaw = f.wind_u || 0;
          windVRaw = f.wind_v || 0;
        }

        // Normalize matching iOS logic
        const precip = Math.min(Math.max(precipRaw / 200.0, 0.0), 1.0) * 100;
        const moisture = Math.min(Math.max(moistureRaw / 50.0, 0.0), 1.0) * 100;
        const ndvi = Math.min(Math.max(ndviRaw, 0.0), 1.0) * 100;
        const lst = Math.min(Math.max(lstRaw / 60.0, 0.0), 1.0) * 100;
        const windSpeed = Math.sqrt(windURaw * windURaw + windVRaw * windVRaw);
        const windSpeedNorm = Math.min(Math.max(windSpeed / 15.0, 0.0), 1.0) * 100;
        const windDirNorm = ((Math.atan2(-windURaw, -windVRaw) * 180 / Math.PI + 180) / 360.0) * 100;

        const normalizedData = [
          { subject: t('home.risk_precipitation', 'Precipitation'), A: precip, fullMark: 100 },
          { subject: t('home.risk_soil_moisture', 'Soil Moisture'), A: moisture, fullMark: 100 },
          { subject: t('home.risk_vegetation', 'Vegetation (NDVI)'), A: ndvi, fullMark: 100 },
          { subject: t('home.risk_temperature', 'Temperature (LST)'), A: lst, fullMark: 100 },
          { subject: t('home.risk_wind_speed', 'Wind Speed'), A: windSpeedNorm, fullMark: 100 },
          { subject: t('home.risk_wind_direction', 'Wind Direction'), A: windDirNorm, fullMark: 100 },
        ];

        setData(normalizedData);
        setIsLoading(false);
      } catch (err) {
        console.error('Error fetching risk tiles:', err);
        if (isMounted) setIsLoading(false);
      }
    }

    fetchRiskData();

    return () => {
      isMounted = false;
    };
  }, [location, t]);

  return (
    <div className="risk-graph-container" style={{ position: 'relative' }}>
      {isLoading && (
        <div style={{
          position: 'absolute', top: 0, left: 0, right: 0, bottom: 0,
          display: 'flex', alignItems: 'center', justifyContent: 'center',
          background: 'rgba(0,0,0,0.2)', zIndex: 10, borderRadius: '20px',
          backdropFilter: 'blur(4px)', WebkitBackdropFilter: 'blur(4px)'
        }}>
          <div style={{ color: 'var(--forest)', fontFamily: 'var(--font-mono)', fontSize: '0.8rem', letterSpacing: '0.1em', textTransform: 'uppercase' }}>Loading region data…</div>
        </div>
      )}
      {!isLoading && !hasTile && (
        <div style={{
          position: 'absolute', left: 0, right: 0, bottom: 12,
          textAlign: 'center', zIndex: 10, pointerEvents: 'none',
          fontFamily: 'var(--font-mono)', fontSize: '0.72rem', letterSpacing: '0.04em',
          color: 'var(--sage)', padding: '0 1rem'
        }}>
          {t('risk.no_tile', 'No risk-tile data for this area yet — try a location in an active locust region.')}
        </div>
      )}
      <ResponsiveContainer width="100%" height="100%">
        <RadarChart cx="50%" cy="50%" outerRadius="70%" data={data}>
          <PolarGrid gridType="polygon" stroke="#d7cfbd" />
          <PolarAngleAxis
            dataKey="subject"
            tick={{ fill: '#15201a', fontSize: 12, fontWeight: 500 }}
          />
          <PolarRadiusAxis angle={30} domain={[0, 100]} tick={false} axisLine={false} />
          <Tooltip
            contentStyle={{
              backgroundColor: '#f4f1e8',
              border: '1px solid #d7cfbd',
              borderRadius: '3px',
              color: '#15201a'
            }}
            itemStyle={{ color: '#2f5e3a' }}
            formatter={(value) => [`${value.toFixed(0)}%`, t('home.risk_level', 'Risk Level')]}
          />
          <Radar
            name="Risk"
            dataKey="A"
            stroke="#2f5e3a"
            strokeWidth={2.5}
            fill="#4f9a52"
            fillOpacity={0.35}
            isAnimationActive={true}
            animationBegin={0}
            animationDuration={800}
            animationEasing="ease-out"
          />
        </RadarChart>
      </ResponsiveContainer>
    </div>
  );
};

export default RiskGraph;
