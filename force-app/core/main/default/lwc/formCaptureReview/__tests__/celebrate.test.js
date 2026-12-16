import { milestoneCrossed, buildConfetti } from '../celebrate';

describe('celebrate', () => {
    it('deteta marcos em números e em percentagem do total', () => {
        expect(milestoneCrossed(9, 10, 1000)).toEqual({ kind: 'count', value: 10 });
        expect(milestoneCrossed(49, 50, 1000)).toEqual({ kind: 'count', value: 50 });
        expect(milestoneCrossed(10, 11, 1000)).toBeNull();
        expect(milestoneCrossed(155, 156, 622)).toEqual({ kind: 'share', value: 25 });
        expect(milestoneCrossed(310, 311, 622)).toEqual({ kind: 'share', value: 50 });
        expect(milestoneCrossed(621, 622, 622)).toEqual({ kind: 'share', value: 100 });
        expect(milestoneCrossed(5, 5, 622)).toBeNull();
    });

    it('cria mais confetes nos marcos, cada um com a sua animação', () => {
        const small = buildConfetti(false);
        const big = buildConfetti(true);
        expect(small.pieces.length).toBe(60);
        expect(big.pieces.length).toBe(140);
        expect(big.durationMs).toBeGreaterThan(small.durationMs);
        expect(small.pieces[0].style).toMatch(/animation-duration:\d+ms/);
        expect(small.pieces[0].style).toContain('--fcr-drift');
    });

    it('não mostra confetes a quem pediu para reduzir o movimento', () => {
        const original = window.matchMedia;
        window.matchMedia = () => ({ matches: true });
        expect(buildConfetti(true).pieces).toEqual([]);
        window.matchMedia = original;
    });
});
