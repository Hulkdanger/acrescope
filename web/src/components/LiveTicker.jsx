import { useState, useEffect } from 'react';
import './LiveTicker.css';
import { useTranslation } from 'react-i18next';
import { doc, onSnapshot } from 'firebase/firestore';
import { db } from '../firebase';

function getRelativeTime(dateString) {
  const date = new Date(dateString);
  const now = new Date();
  const diffInSeconds = Math.floor((now - date) / 1000);
  
  if (diffInSeconds < 60) return `${diffInSeconds} secs ago`;
  const diffInMinutes = Math.floor(diffInSeconds / 60);
  if (diffInMinutes < 60) return `${diffInMinutes} mins ago`;
  const diffInHours = Math.floor(diffInMinutes / 60);
  if (diffInHours < 24) return `${diffInHours} hours ago`;
  const diffInDays = Math.floor(diffInHours / 24);
  return `${diffInDays} days ago`;
}

export default function LiveTicker() {
  const { t } = useTranslation();
  const [sightings, setSightings] = useState([]);

  useEffect(() => {
    const unsub = onSnapshot(doc(db, 'metadata/liveTicker'), (docSnap) => {
      if (docSnap.exists()) {
        const data = docSnap.data();
        if (data && Array.isArray(data.sightings)) {
          const formattedSightings = data.sightings.map(s => ({
            ...s,
            time: getRelativeTime(s.date)
          }));
          setSightings(formattedSightings);
        }
      }
    });
    return () => unsub();
  }, []);

  if (!sightings || sightings.length === 0) {
    return null; // hide ticker if no data
  }

  return (
    <div className="live-ticker-container">
      <div className="ticker-label">
        <span className="pulsing-dot"></span>
        {t('home.live_updates', 'Live Updates')}
      </div>
      <div className="ticker-wrapper">
        <div className="ticker-track">
          {/* Double the content for smooth infinite scrolling */}
          {[...sightings, ...sightings].map((sighting, index) => (
            <div key={`${sighting.id}-${index}`} className="ticker-item">
              <span className={`risk-badge risk-${sighting.risk.toLowerCase()}`}>
                {sighting.risk} Risk
              </span>
              <span className="ticker-type">{sighting.type}</span>
              <span className="ticker-location">reported near {sighting.location}</span>
              <span className="ticker-time">({sighting.time})</span>
            </div>
          ))}
        </div>
      </div>
    </div>
  );
}
