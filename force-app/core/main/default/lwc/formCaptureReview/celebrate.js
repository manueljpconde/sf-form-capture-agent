/**
 * Confetti made of small elements animated with CSS (no canvas, no animation loop in code), so it runs
 * the same way under Lightning Web Security. Nothing is shown when the user asked to reduce motion.
 */
const COLORS = ['#0176d3', '#2e844a', '#fe9339', '#ba01ff', '#06a59a', '#ffd700'];

export function prefersReducedMotion() {
    return typeof window !== 'undefined' && typeof window.matchMedia === 'function'
        && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
}

/** Milestones crossed between two counts: fixed numbers and shares of the total. */
export function milestoneCrossed(before, after, total) {
    if (!(after > before)) return null;
    const counts = [10, 50, 100, 250, 500, 1000];
    for (const n of counts.slice().reverse()) {
        if (before < n && after >= n) return { kind: 'count', value: n };
    }
    if (total > 0) {
        for (const p of [100, 75, 50, 25]) {
            const threshold = Math.ceil((total * p) / 100);
            if (before < threshold && after >= threshold) return { kind: 'share', value: p };
        }
    }
    return null;
}

/**
 * Pieces of confetti for the template. Each piece carries its own position, colour, size, delay,
 * duration, drift and rotation as inline CSS (the fall itself is a CSS animation).
 * @param {boolean} big milestone: more pieces, longer
 * @returns {{pieces: Array<{key: string, style: string}>, durationMs: number}}
 */
export function buildConfetti(big) {
    if (prefersReducedMotion()) return { pieces: [], durationMs: 0 };
    const count = big ? 140 : 60;
    const maxDuration = big ? 3200 : 2000;
    const pieces = [];
    for (let i = 0; i < count; i++) {
        const left = Math.round(Math.random() * 100);
        const w = 6 + Math.round(Math.random() * 6);
        const h = Math.round(w * 0.45);
        const delay = Math.round(Math.random() * (big ? 700 : 400));
        const duration = Math.round(maxDuration * (0.6 + Math.random() * 0.4)) - delay;
        const drift = Math.round((Math.random() - 0.5) * 220);
        const rot = Math.round((Math.random() - 0.5) * 1080);
        pieces.push({
            key: `c${i}`,
            style: `left:${left}%;width:${w}px;height:${h}px;background-color:${COLORS[i % COLORS.length]};`
                + `animation-delay:${delay}ms;animation-duration:${Math.max(600, duration)}ms;`
                + `--fcr-drift:${drift}px;--fcr-rot:${rot}deg;`
        });
    }
    return { pieces, durationMs: maxDuration + 200 };
}
