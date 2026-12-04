import { useState } from 'react';
import { useTranslation } from 'react-i18next';
import { collection, addDoc, GeoPoint, Timestamp } from 'firebase/firestore';
import { db } from '../firebase';
import LocationPicker from '../components/LocationPicker';
import { useSEO } from '../useSEO';

function getInstallId() {
  let id = localStorage.getItem('acrescope_install_id');
  if (!id) {
    id = crypto.randomUUID ? crypto.randomUUID() : Math.random().toString(36).substring(2) + Date.now().toString(36);
    localStorage.setItem('acrescope_install_id', id);
  }
  return id;
}

// Countries matching the iOS app list
const COUNTRIES = [
  'Afghanistan', 'Albania', 'Algeria', 'Andorra', 'Angola', 'Antigua and Barbuda',
  'Argentina', 'Armenia', 'Australia', 'Austria', 'Azerbaijan', 'Bahamas', 'Bahrain',
  'Bangladesh', 'Barbados', 'Belarus', 'Belgium', 'Belize', 'Benin', 'Bhutan',
  'Bolivia', 'Bosnia and Herzegovina', 'Botswana', 'Brazil', 'Brunei', 'Bulgaria',
  'Burkina Faso', 'Burundi', 'Cabo Verde', 'Cambodia', 'Cameroon', 'Canada',
  'Central African Republic', 'Chad', 'Chile', 'China', 'Colombia', 'Comoros',
  'Congo', 'Costa Rica', 'Croatia', 'Cuba', 'Cyprus', 'Czech Republic',
  'Democratic Republic of the Congo', 'Denmark', 'Djibouti', 'Dominica',
  'Dominican Republic', 'East Timor (Timor-Leste)', 'Ecuador', 'Egypt',
  'El Salvador', 'Equatorial Guinea', 'Eritrea', 'Estonia', 'Eswatini', 'Ethiopia',
  'Fiji', 'Finland', 'France', 'Gabon', 'Gambia', 'Georgia', 'Germany', 'Ghana',
  'Greece', 'Grenada', 'Guatemala', 'Guinea', 'Guinea-Bissau', 'Guyana', 'Haiti',
  'Honduras', 'Hungary', 'Iceland', 'India', 'Indonesia', 'Iran', 'Iraq', 'Ireland',
  'Israel', 'Italy', 'Ivory Coast', 'Jamaica', 'Japan', 'Jordan', 'Kazakhstan',
  'Kenya', 'Kiribati', 'Kosovo', 'Kuwait', 'Kyrgyzstan', 'Laos', 'Latvia', 'Lebanon',
  'Lesotho', 'Liberia', 'Libya', 'Liechtenstein', 'Lithuania', 'Luxembourg',
  'Madagascar', 'Malawi', 'Malaysia', 'Maldives', 'Mali', 'Malta', 'Marshall Islands',
  'Mauritania', 'Mauritius', 'Mexico', 'Micronesia', 'Moldova', 'Monaco', 'Mongolia',
  'Montenegro', 'Morocco', 'Mozambique', 'Myanmar', 'Namibia', 'Nauru', 'Nepal',
  'Netherlands', 'New Zealand', 'Nicaragua', 'Niger', 'Nigeria', 'North Korea',
  'North Macedonia', 'Norway', 'Oman', 'Pakistan', 'Palau', 'Palestine', 'Panama',
  'Papua New Guinea', 'Paraguay', 'Peru', 'Philippines', 'Poland', 'Portugal',
  'Qatar', 'Romania', 'Russia', 'Rwanda', 'Saint Kitts and Nevis', 'Saint Lucia',
  'Saint Vincent and the Grenadines', 'Samoa', 'San Marino', 'Sao Tome and Principe',
  'Saudi Arabia', 'Senegal', 'Serbia', 'Seychelles', 'Sierra Leone', 'Singapore',
  'Slovakia', 'Slovenia', 'Solomon Islands', 'Somalia', 'South Africa', 'South Korea',
  'South Sudan', 'Spain', 'Sri Lanka', 'Sudan', 'Suriname', 'Sweden', 'Switzerland',
  'Syria', 'Taiwan', 'Tajikistan', 'Tanzania', 'Thailand', 'Togo', 'Tonga',
  'Trinidad and Tobago', 'Tunisia', 'Turkey', 'Turkmenistan', 'Tuvalu', 'Uganda',
  'Ukraine', 'United Arab Emirates', 'United Kingdom', 'United States', 'Uruguay',
  'Uzbekistan', 'Vanuatu', 'Vatican City', 'Venezuela', 'Vietnam', 'Yemen', 'Zambia',
  'Zimbabwe'
];

export default function UploadSighting() {
  const { t } = useTranslation();
  useSEO({
    title: 'Report a Locust Sighting — AcreScope',
    description: "Spotted locusts? Report a sighting to AcreScope's global network in seconds. Your report helps farmers and agencies track swarm movement in real time.",
    path: '/upload',
  });

  const [formData, setFormData] = useState({
    date: '',
    country: '',
    maturity: '',
    breeding: '',
    behaviour: ''
  });

  const [location, setLocation] = useState(null);
  const [isSubmitting, setIsSubmitting] = useState(false);

  const handleChange = (e) => {
    const { name, value } = e.target;
    setFormData(prev => ({
      ...prev,
      [name]: value
    }));
  };

  const handleSubmit = async (e) => {
    e.preventDefault();
    if (!location) {
      alert("Please select a location.");
      return;
    }
    if (!formData.date) {
      alert("Please select a date.");
      return;
    }

    setIsSubmitting(true);
    try {
      const delayedTime = new Date(Date.now() + 2 * 60 * 60 * 1000); // 2 hours delay
      
      const observationData = {
        location: new GeoPoint(location.lat, location.lng),
        obsDate: Timestamp.fromDate(new Date(formData.date)),
        Country: formData.country || location.name.split(',').pop().trim(),
        Maturity: formData.maturity || 'N/A',
        Breeding: formData.breeding || 'N/A',
        Behaviour: formData.behaviour || 'N/A',
        UCG: 'Yes',
        scheduledTime: Timestamp.fromDate(delayedTime),
        isScheduled: true,
        installID: getInstallId(),
        Verified: ''
      };

      await addDoc(collection(db, 'scheduledLocustObservations'), observationData);
      
      alert(t('upload.observation_uploaded') || "Observation submitted successfully!");
      
      // Reset form
      setFormData({ date: '', country: '', maturity: '', breeding: '', behaviour: '' });
      setLocation(null);
    } catch (err) {
      console.error("Error submitting observation:", err);
      alert("Failed to submit observation. Please try again.");
    } finally {
      setIsSubmitting(false);
    }
  };

  return (
    <div className="page">
      <div className="container">
        <div className="page-head">
          <div className="kicker">{t('upload.kicker', 'Community network')}</div>
          <h1 className="display-lg">{t('upload.title')}</h1>
          <p>{t('upload.subtitle', 'See a swarm? Add it to the map and warn everyone nearby in seconds. No account required.')}</p>
        </div>

        <div className="form-card">
          <form onSubmit={handleSubmit}>
            {/* Location Picker */}
            <div className="form-group" style={{ position: 'relative', zIndex: 10 }}>
              <label className="form-label">
                {t('upload.location_label')} *
              </label>
              <LocationPicker location={location} onLocationSelect={setLocation} />
            </div>

            {/* Date Picker */}
            <div className="form-group">
              <label className="form-label" htmlFor="date">
                {t('upload.date_label')} <span className="optional">({t('upload.optional')})</span>
              </label>
              <input 
                type="date" 
                id="date" 
                name="date" 
                className="form-control" 
                value={formData.date}
                onChange={handleChange}
              />
            </div>

            {/* Country Dropdown */}
            <div className="form-group">
              <label className="form-label" htmlFor="country">
                {t('upload.country_label')} <span className="optional">({t('upload.optional')})</span>
              </label>
              <select 
                id="country" 
                name="country" 
                className="form-control"
                value={formData.country}
                onChange={handleChange}
              >
                <option value="">{t('upload.select')} {t('upload.country_label')}</option>
                {COUNTRIES.map(country => (
                  <option key={country} value={country}>{country}</option>
                ))}
              </select>
            </div>

            {/* Maturity Dropdown */}
            <div className="form-group">
              <label className="form-label" htmlFor="maturity">
                {t('upload.maturity_label')} <span className="optional">({t('upload.optional')})</span>
              </label>
              <select 
                id="maturity" 
                name="maturity" 
                className="form-control"
                value={formData.maturity}
                onChange={handleChange}
              >
                <option value="">{t('upload.select')} {t('upload.maturity_label')}</option>
                <option value="Mature">{t('upload.maturity_mature')}</option>
                <option value="Immature">{t('upload.maturity_immature')}</option>
              </select>
            </div>

            {/* Breeding Dropdown */}
            <div className="form-group">
              <label className="form-label" htmlFor="breeding">
                {t('upload.breeding_label')} <span className="optional">({t('upload.optional')})</span>
              </label>
              <select 
                id="breeding" 
                name="breeding" 
                className="form-control"
                value={formData.breeding}
                onChange={handleChange}
              >
                <option value="">{t('upload.select')} {t('upload.breeding_label')}</option>
                <option value="Breeding">{t('upload.breeding_yes')}</option>
                <option value="Not Breeding">{t('upload.breeding_no')}</option>
              </select>
            </div>

            {/* Behaviour Dropdown */}
            <div className="form-group">
              <label className="form-label" htmlFor="behaviour">
                {t('upload.behaviour_label')} <span className="optional">({t('upload.optional')})</span>
              </label>
              <select 
                id="behaviour" 
                name="behaviour" 
                className="form-control"
                value={formData.behaviour}
                onChange={handleChange}
              >
                <option value="">{t('upload.select')} {t('upload.behaviour_label')}</option>
                <option value="Scattered">{t('upload.behaviour_scattered')}</option>
                <option value="Groups">{t('upload.behaviour_groups')}</option>
                <option value="Swarms">{t('upload.behaviour_swarms')}</option>
              </select>
            </div>

            <div className="form-submit">
              <button
                type="submit"
                className="btn btn-primary"
                style={{ opacity: isSubmitting ? 0.7 : 1 }}
                disabled={isSubmitting}
              >
                {isSubmitting ? t('upload.submitting', 'Submitting…') : t('upload.submit')}
              </button>
            </div>
          </form>
        </div>
      </div>
    </div>
  );
}
