import { useTranslation } from 'react-i18next';
import { useSEO } from '../useSEO';

const SOURCES = [
  { product: 'NASA GPM IMERG', key: 'data_sources.precip', fallback: 'Precipitation' },
  { product: 'NASA GLDAS NOAH', key: 'data_sources.soil', fallback: 'Soil moisture' },
  { product: 'NASA MODIS MOD13Q1', key: 'data_sources.ndvi', fallback: 'Vegetation (NDVI)' },
  { product: 'NASA MODIS MOD11A1', key: 'data_sources.lst', fallback: 'Land surface temperature' },
  { product: 'ECMWF ERA5-Land Hourly', key: 'data_sources.wind', fallback: 'Wind speed and direction' },
];

export default function AboutUs() {
  const { t } = useTranslation();
  useSEO({
    title: 'About AcreScope — Data & Science Behind Locust Intelligence',
    description: 'How AcreScope works: NASA satellite data, environmental risk models, and field sightings combined to help farmers and agencies stay ahead of desert locust swarms.',
    path: '/about',
  });

  return (
    <div className="page">
      <div className="container">
        <div className="page-head">
          <div className="kicker">{t('about.kicker', 'About Us')}</div>
          <h1 className="display-lg">{t('about.title', 'Sources and citations')}</h1>
          <p>{t('about.intro', "AcreScope helps farmers, agronomists, and field teams see and share locust activity quickly. This page documents the data and science behind it.")}</p>
        </div>

        <div className="about-doc">
          <section className="about-block">
            <h2 className="about-h">{t('about.data_title', 'Data and processing')}</h2>
            <p className="about-lead">{t('about.data_intro', "AcreScope's predictive model uses environmental data from:")}</p>
            <ul className="about-sources">
              {SOURCES.map((s) => (
                <li key={s.product}>
                  <span className="src-name">{s.product}</span>
                  <span className="src-use">{t(s.key, s.fallback)}</span>
                </li>
              ))}
            </ul>
          </section>

          <section className="about-block">
            <h2 className="about-h">{t('about.fao_title', 'Locust observations')}</h2>
            <p>{t('about.fao_body', 'Locust observation data is sourced from the FAO Desert Locust RAMSES database, accessed via the FAO Locust Hub. This data is the result of field surveys and control operations on desert locust conducted by the FAO member countries.')}</p>
            <p>{t('about.fao_thanks', 'We wish to express our gratitude to the Food and Agriculture Organization of the United Nations (FAO), its three Desert Locust Regional Commissions (CLCPRO, CRC, and SWAC), and the member countries for the shared data.')}</p>
            <a className="about-link" href="https://locust-hub-hqfao.hub.arcgis.com/" target="_blank" rel="noopener noreferrer">FAO Locust Hub ↗</a>
          </section>

          <section className="about-block">
            <h2 className="about-h">{t('about.gee_title', 'Satellite processing')}</h2>
            <p>{t('about.gee_body', 'Satellite features were processed using Google Earth Engine (Gorelick, N., Hancher, M., Dixon, M., Ilyushchenko, S., Thau, D., and Moore, R., 2017. Remote Sensing of Environment, 202, 18–27). Wind fields are derived from the ECMWF ERA5-Land Hourly dataset (ECMWF/ERA5_LAND/HOURLY) accessed through Earth Engine.')}</p>
          </section>

          <section className="about-block">
            <h2 className="about-h">{t('about.disclaimer_title', 'Disclaimer')}</h2>
            <p>{t('about.disclaimer_nasa', 'NASA and the U.S. Geological Survey (USGS) do not endorse this application. The use of NASA/USGS data does not constitute or imply endorsement, recommendation, or favoring by NASA, USGS, or the U.S. Government of any specific commercial products, processes, or services.')}</p>
            <p>{t('about.disclaimer_fao', 'The use of FAO data does not imply the expression of any opinion on the part of FAO concerning the legal or development status of any country or territory. FAO does not endorse this application.')}</p>
            <p>{t('about.disclaimer_independent', 'Google does not endorse this application. AcreScope is an independent project and is not affiliated with NASA, USGS, FAO, or Google.')}</p>
          </section>

          <p className="about-contact">{t('about.contact_line', 'Questions or ideas? Email AcreScopeApp@gmail.com.')}</p>
        </div>
      </div>
    </div>
  );
}
