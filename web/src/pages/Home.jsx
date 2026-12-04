import { useTranslation } from 'react-i18next';
import { useSEO } from '../useSEO';
import Hero from '../components/Hero';
import LiveTicker from '../components/LiveTicker';
import ThreatSection from '../components/ThreatSection';
import MapPreview from '../components/MapPreview';
import ImpactStats from '../components/ImpactStats';
import RiskModel from '../components/RiskModel';
import FeatureShowcase from '../components/FeatureShowcase';
import AppGallery from '../components/AppGallery';
import HowItWorks from '../components/HowItWorks';
import WhySection from '../components/WhySection';
import FinalCTA from '../components/FinalCTA';
import Reveal from '../components/Reveal';

export default function Home() {
  const { t } = useTranslation();
  useSEO({
    title: 'AcreScope — Desert Locust Tracking & Swarm Alerts',
    description: 'Real-time desert locust intelligence. Track swarms on a live map, read environmental risk forecasts, and get alerts before swarms reach your fields.',
    path: '/',
  });

  return (
    <>
      <Hero />
      <LiveTicker />
      <ThreatSection />

      <section className="section section--dark grain" id="intelligence">
        <div className="container">
          <div className="section-head">
            <Reveal as="div" className="kicker">{t('intel.kicker', 'Live intelligence')}</Reveal>
            <Reveal as="h2" className="display-lg" delay={0.05}>
              {t('home.live_intelligence_title', 'Watch the swarm move.')}
            </Reveal>
            <Reveal as="p" className="lead" delay={0.1}>
              {t('home.live_intelligence_desc', 'Real-time sightings from the global network. Pan the map; the list follows. Prepare before they arrive.')}
            </Reveal>
          </div>
          <Reveal delay={0.1}>
            <MapPreview />
          </Reveal>
        </div>
      </section>

      <ImpactStats />
      <RiskModel />
      <FeatureShowcase />
      <AppGallery />
      <HowItWorks />
      <WhySection />
      <FinalCTA />
    </>
  );
}
