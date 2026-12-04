import { useState, useEffect, useRef } from 'react';
import './LocationPicker.css';

const LocationPicker = ({ location, onLocationSelect }) => {
  const [query, setQuery] = useState(location?.name || '');
  const [results, setResults] = useState([]);
  const [isOpen, setIsOpen] = useState(false);
  const [isLoadingLoc, setIsLoadingLoc] = useState(false);
  
  const dropdownRef = useRef(null);

  // Sync the input when the selected location changes from outside this component.
  useEffect(() => {
    if (location && location.name && location.name !== query && !isOpen) {
      // eslint-disable-next-line react-hooks/set-state-in-effect
      setQuery(location.name);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [location, isOpen]);

  useEffect(() => {
    const handleClickOutside = (event) => {
      if (dropdownRef.current && !dropdownRef.current.contains(event.target)) {
        setIsOpen(false);
      }
    };
    document.addEventListener('mousedown', handleClickOutside);
    return () => document.removeEventListener('mousedown', handleClickOutside);
  }, []);

  useEffect(() => {
    const searchTimeout = setTimeout(() => {
      if (query.trim().length > 2 && isOpen) {
        fetch(`https://nominatim.openstreetmap.org/search?q=${encodeURIComponent(query)}&format=json&limit=5&featuretype=city,settlement`)
          .then((res) => res.json())
          .then((data) => {
            setResults(data);
          })
          .catch((err) => console.error('Nominatim error:', err));
      } else {
        setResults([]);
      }
    }, 500);

    return () => clearTimeout(searchTimeout);
  }, [query, isOpen]);

  const handleSelect = (item) => {
    setQuery(item.display_name.split(',')[0]);
    setIsOpen(false);
    onLocationSelect({
      lat: parseFloat(item.lat),
      lng: parseFloat(item.lon),
      name: item.display_name
    });
  };

  const handleMyLocation = () => {
    if ('geolocation' in navigator) {
      setIsLoadingLoc(true);
      navigator.geolocation.getCurrentPosition(
        (position) => {
          const { latitude, longitude } = position.coords;
          fetch(`https://nominatim.openstreetmap.org/reverse?lat=${latitude}&lon=${longitude}&format=json`)
            .then((res) => res.json())
            .then((data) => {
              const name = data.address?.city || data.address?.town || data.address?.village || data.display_name.split(',')[0];
              setQuery(name);
              onLocationSelect({
                lat: latitude,
                lng: longitude,
                name: data.display_name
              });
              setIsLoadingLoc(false);
            })
            .catch(() => {
              setIsLoadingLoc(false);
              onLocationSelect({
                lat: latitude,
                lng: longitude,
                name: 'Your Location'
              });
            });
        },
        (error) => {
          console.error('Geolocation error:', error);
          setIsLoadingLoc(false);
          alert('Could not get your location. Please check browser permissions.');
        }
      );
    } else {
      alert('Geolocation is not supported by your browser.');
    }
  };

  return (
    <div className="location-picker-container" ref={dropdownRef}>
      <div className="location-picker-input-wrapper">
        <svg className="search-icon" fill="none" stroke="currentColor" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">
          <path strokeLinecap="round" strokeLinejoin="round" strokeWidth="2" d="M21 21l-6-6m2-5a7 7 0 11-14 0 7 7 0 0114 0z"></path>
        </svg>
        <input
          type="text"
          className="location-picker-input"
          placeholder="Search for a city..."
          value={query}
          onChange={(e) => {
            setQuery(e.target.value);
            setIsOpen(true);
          }}
          onFocus={() => {
            if (query.trim().length > 0) setIsOpen(true);
          }}
        />
        <button 
          className={`my-location-btn ${isLoadingLoc ? 'loading' : ''}`}
          onClick={handleMyLocation}
          title="Use my current location"
        >
          <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
            <circle cx="12" cy="12" r="10"></circle>
            <circle cx="12" cy="12" r="3"></circle>
          </svg>
        </button>
      </div>
      
      {isOpen && results.length > 0 && (
        <div className="location-dropdown">
          {results.map((item) => (
            <div 
              key={item.place_id} 
              className="location-dropdown-item"
              onClick={() => handleSelect(item)}
            >
              <span className="location-dropdown-item-name">{item.display_name.split(',')[0]}</span>
              <span className="location-dropdown-item-sub">{item.display_name.split(',').slice(1).join(',')}</span>
            </div>
          ))}
        </div>
      )}
    </div>
  );
};

export default LocationPicker;
