import { useState, useEffect, useRef } from 'react';
import Map, { Marker } from 'react-map-gl/maplibre';
import { collection, query, where, orderBy, limit, getDocs } from 'firebase/firestore';
import { db } from '../firebase';
import 'maplibre-gl/dist/maplibre-gl.css';
import './MapPreview.css';

export default function MapPreview() {
  const [allReports, setAllReports] = useState([]);
  const [visibleReports, setVisibleReports] = useState([]);
  const [selectedReportId, setSelectedReportId] = useState(null);
  
  const mapRef = useRef(null);
  const listRefs = useRef({});

  useEffect(() => {
    // Fetch from Firestore
    async function fetchObservations() {
      try {
        const cutoff = new Date();
        cutoff.setDate(cutoff.getDate() - 120);

        const q = query(
          collection(db, 'locustObservations'),
          where('obsDate', '>=', cutoff),
          orderBy('obsDate', 'desc'),
          limit(2000)
        );

        const snapshot = await getDocs(q);
        const records = snapshot.docs.map(doc => {
          const data = doc.data();
          const lat = data.location?.latitude ?? data.lat;
          const lng = data.location?.longitude ?? data.lng ?? data.lon;
          return {
            id: doc.id,
            ...data,
            lat,
            lng
          };
        }).filter(r => {
          const typeVal = r.RAMSES_Locust_Type ? r.RAMSES_Locust_Type.toString().toUpperCase() : '';
          return r.lat != null && r.lng != null && typeVal !== 'NO LOCUST';
        });

        setAllReports(records);
        // Initially show top 50, then we will filter by viewport bounds
        setVisibleReports(records.slice(0, 50));
      } catch (err) {
        console.error("Error fetching locust observations:", err);
      }
    }
    
    fetchObservations();
  }, []);

  // Filter visible reports when map moves
  const onMoveEnd = () => {
    if (!mapRef.current) return;
    const bounds = mapRef.current.getBounds();
    if (!bounds) return;

    const visible = allReports.filter(r => {
      return (
        r.lng >= bounds.getWest() &&
        r.lng <= bounds.getEast() &&
        r.lat >= bounds.getSouth() &&
        r.lat <= bounds.getNorth()
      );
    });

    // Sort by date desc
    visible.sort((a, b) => {
      const dateA = a.obsDate?.toDate() || new Date(0);
      const dateB = b.obsDate?.toDate() || new Date(0);
      return dateB - dateA;
    });

    // Limit to prevent huge UI lists
    setVisibleReports(visible.slice(0, 100));
  };

  // Click List -> Fly Map
  const handleReportClick = (report) => {
    setSelectedReportId(report.id);
    if (mapRef.current) {
      mapRef.current.flyTo({
        center: [report.lng, report.lat],
        zoom: 8,
        duration: 1200
      });
    }
  };

  // Click Marker -> Scroll List
  const handleMarkerClick = (e, report) => {
    e.originalEvent.stopPropagation();
    setSelectedReportId(report.id);
    const itemRef = listRefs.current[report.id];
    if (itemRef) {
      itemRef.scrollIntoView({ behavior: 'smooth', block: 'center' });
    }
  };

  const getMarkerColor = (type) => {
    switch (type) {
      case 'SWARM': return '#e74c3c';
      case 'BAND': return '#3498db';
      case 'HOPPER': return '#2ecc71';
      case 'ADULT': return '#f1c40f';
      default: return '#e74c3c';
    }
  };

  return (
    <div className="map-preview-container">
      <div className="map-preview-layout">
        
        {/* Map Section */}
        <div className="map-section">
          <Map
            ref={mapRef}
            initialViewState={{
              longitude: 45,
              latitude: 15,
              zoom: 3
            }}
            mapStyle="https://basemaps.cartocdn.com/gl/dark-matter-gl-style/style.json"
            interactive={true}
            onMoveEnd={onMoveEnd}
            onClick={() => setSelectedReportId(null)}
          >
            {allReports.map((report) => (
              <Marker
                key={report.id}
                longitude={report.lng}
                latitude={report.lat}
                onClick={(e) => handleMarkerClick(e, report)}
                style={{ cursor: 'pointer', zIndex: selectedReportId === report.id ? 100 : 1 }}
              >
                <div 
                  className={`custom-marker ${selectedReportId === report.id ? 'active' : ''}`}
                  style={{
                    backgroundColor: getMarkerColor(report.RAMSES_Locust_Type),
                    width: selectedReportId === report.id ? '16px' : '10px',
                    height: selectedReportId === report.id ? '16px' : '10px',
                    borderRadius: '50%',
                    border: '2px solid white',
                    boxShadow: selectedReportId === report.id ? '0 0 0 4px rgba(0,0,0,0.1)' : '0 2px 4px rgba(0,0,0,0.3)',
                    transition: 'all 0.2s ease'
                  }}
                />
              </Marker>
            ))}
          </Map>
        </div>

        {/* Reports List Section */}
        <div className="reports-section">
          <div className="reports-header">
            <h3>Sightings In View</h3>
            <span className="live-badge">Live</span>
          </div>
          
          <div className="reports-list">
            {visibleReports.length > 0 ? (
              visibleReports.map((report) => {
                const type = report.RAMSES_Locust_Type || 'Swarm';
                let dateStr = 'Recent';
                if (report.obsDate) {
                  // handle firestore timestamp
                  const d = report.obsDate.toDate ? report.obsDate.toDate() : new Date(report.obsDate);
                  dateStr = d.toLocaleDateString();
                }
                const location = report.Country || report.cntry || 'Unknown Location';
                const isSelected = selectedReportId === report.id;
                
                return (
                  <div 
                    key={report.id} 
                    ref={el => listRefs.current[report.id] = el}
                    className={`report-item ${isSelected ? 'selected' : ''}`}
                    onClick={() => handleReportClick(report)}
                  >
                    <div className="report-icon" style={{ backgroundColor: `${getMarkerColor(type)}20`, color: getMarkerColor(type) }}>
                      <svg fill="none" viewBox="0 0 24 24" strokeWidth={2} stroke="currentColor">
                        <path strokeLinecap="round" strokeLinejoin="round" d="M15 10l4.553-2.276A1 1 0 0121 8.618v6.764a1 1 0 01-.447.894L15 14M5 18h8a2 2 0 002-2V8a2 2 0 00-2-2H5a2 2 0 00-2 2v8a2 2 0 002 2z" />
                      </svg>
                    </div>
                    <div className="report-details">
                      <div className="report-title">{location}</div>
                      <div className="report-meta">
                        <span className="report-type" style={{ color: getMarkerColor(type) }}>{type}</span> • <span className="report-date">{dateStr}</span>
                      </div>
                    </div>
                  </div>
                );
              })
            ) : (
              <div className="empty-reports">
                {allReports.length === 0 ? 'Loading reports...' : 'No sightings visible in this map area. Pan the map to explore.'}
              </div>
            )}
          </div>
        </div>

      </div>
    </div>
  );
}
