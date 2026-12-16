import { milestoneCrossed, launchConfetti } from '../celebrate';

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

    it('não falha sem canvas disponível', () => {
        expect(() => launchConfetti(null)).not.toThrow();
        expect(() => launchConfetti(document.createElement('canvas'))).not.toThrow();
    });
});
