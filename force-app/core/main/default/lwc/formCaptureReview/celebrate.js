/**
 * Short confetti burst on a canvas laid over the card. No external library.
 * Does nothing when the user asked the system to reduce motion, or when the canvas is not available.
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
 * @param {HTMLCanvasElement} canvas canvas covering the area to celebrate
 * @param {{big?: boolean}} options big = milestone (more confetti, longer)
 */
export function launchConfetti(canvas, options = {}) {
    if (!canvas || prefersReducedMotion()) return;
    const ctx = canvas.getContext && canvas.getContext('2d');
    if (!ctx) return;
    const big = !!options.big;
    const width = (canvas.width = canvas.offsetWidth || 600);
    const height = (canvas.height = canvas.offsetHeight || 300);
    const count = big ? 220 : 90;
    const duration = big ? 3200 : 1700;
    const pieces = [];
    for (let i = 0; i < count; i++) {
        pieces.push({
            x: width / 2 + (Math.random() - 0.5) * width * 0.3,
            y: height * 0.35,
            vx: (Math.random() - 0.5) * (big ? 14 : 10),
            vy: -Math.random() * (big ? 13 : 9) - 3,
            size: 4 + Math.random() * 5,
            rot: Math.random() * Math.PI,
            vr: (Math.random() - 0.5) * 0.3,
            color: COLORS[i % COLORS.length]
        });
    }
    const start = Date.now();
    const frame = () => {
        const t = Date.now() - start;
        ctx.clearRect(0, 0, width, height);
        if (t > duration) return;
        const fade = t > duration * 0.7 ? 1 - (t - duration * 0.7) / (duration * 0.3) : 1;
        pieces.forEach((p) => {
            p.vy += 0.35;
            p.vx *= 0.99;
            p.x += p.vx;
            p.y += p.vy;
            p.rot += p.vr;
            ctx.save();
            ctx.globalAlpha = Math.max(0, fade);
            ctx.translate(p.x, p.y);
            ctx.rotate(p.rot);
            ctx.fillStyle = p.color;
            ctx.fillRect(-p.size / 2, -p.size / 4, p.size, p.size / 2);
            ctx.restore();
        });
        // eslint-disable-next-line @lwc/lwc/no-async-operation
        requestAnimationFrame(frame);
    };
    // eslint-disable-next-line @lwc/lwc/no-async-operation
    requestAnimationFrame(frame);
}
