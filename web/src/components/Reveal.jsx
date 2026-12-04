import { motion, useReducedMotion } from 'motion/react';

/**
 * Scroll-triggered reveal. Fades + slides up once when entering the viewport.
 * Respects prefers-reduced-motion (opacity only, no transform).
 *
 *   <Reveal as="h2" delay={0.1}>Heading</Reveal>
 */
export default function Reveal({
  as = 'div',
  children,
  delay = 0,
  y = 26,
  duration = 0.8,
  amount = 0.25,
  className,
  ...rest
}) {
  const reduce = useReducedMotion();
  const MotionTag = motion[as] || motion.div;

  return (
    <MotionTag
      className={className}
      initial={reduce ? { opacity: 0 } : { opacity: 0, y }}
      whileInView={reduce ? { opacity: 1 } : { opacity: 1, y: 0 }}
      viewport={{ once: true, amount }}
      transition={{ duration, delay, ease: [0.16, 1, 0.3, 1] }}
      {...rest}
    >
      {children}
    </MotionTag>
  );
}
