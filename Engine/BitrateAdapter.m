#import "BitrateAdapter.h"
#include <stdatomic.h>
#import "A2DPCodec.h"
#import "Coexistence.h"
#import "BBLog.h"
#include <os/lock.h>

static const NSUInteger kDropDepth = 3;
static const NSUInteger kDropTwoDepth = 6;
static const double kDropInterval = 0.5;     // after dropping a tier, wait this long before looking again (even at a lower bitrate the backlog takes a while to drain)
static const double kRaiseSeconds = 8;
static const double kProbeFailSeconds = 3;
static const double kProbeHoldSeconds = 30;
static const double kBackoffInitial = 30;
static const double kBackoffMax = 300;
// Slow recovery: a drop this long after a raise still counts as the raise failing. Bluetooth LE mouse and keyboard traffic
// comes and goes with the user's hands (GitHub issue #18): a raise made while the mouse rests holds for the few seconds
// until it moves again, longer than kProbeFailSeconds, so the tier was never locked out and the bitrate bounced every time
static const double kSlowProbeFailSeconds = 12;

// Automatic on 2.4 GHz Wi-Fi, with a Bluetooth LE pointer connected, or always when BBExperiments.slowABR is on
// (A2DPSlowRecoveryCached): wait longer before trying a higher tier and much longer after a failed attempt, so the bitrate
// does not bounce between two tiers under radio coexistence
static BOOL UseSlowRecovery(void) { return A2DPSlowRecoveryCached(); }
static double RaiseSeconds(double requested) {
    BOOL slow = UseSlowRecovery();
    if (requested > 0) return slow ? requested * 2 : requested;
    return slow ? 15 : kRaiseSeconds;
}
static double ProbeFailSeconds(void) { return UseSlowRecovery() ? kSlowProbeFailSeconds : kProbeFailSeconds; }
static double ProbeHoldSeconds(void) { return UseSlowRecovery() ? 60 : kProbeHoldSeconds; }
static double BackoffInitial(void) { return UseSlowRecovery() ? 120 : kBackoffInitial; }
static double BackoffMax(void) { return UseSlowRecovery() ? 600 : kBackoffMax; }

// Persisted in kbps (not tier index) so switching to a different bitrate ladder (e.g. SBC XQ → SBC, or AAC 320k → 192k)
// never applies one ladder's tier index to an unrelated bitrate
typedef struct {
    double ceilingKbps;  // highest bitrate (kbps) allowed while locked out (0 = not locked)
    double remaining;    // how much longer to stay locked
    double backoff;
    double failedKbps;   // bitrate (kbps) of the most recent failed trial raise (0 = none)
    CFAbsoluteTime savedAt;
} Guard;

static NSMutableDictionary<NSString *, NSValue *> *gGuards;
static os_unfair_lock gGuardLock = OS_UNFAIR_LOCK_INIT;

@implementation BitrateAdapter {
    NSString *_name;
    NSString *_key;
    NSArray<NSNumber *> *_tierKbps;
    int _tierCount;
    double _clock;      // duration of audio encoded so far (seconds)
    double _calmSince, _lastDrop;
    int _ceiling;
    double _ceilingUntil, _backoff;
    int _probeTier;     // tier just raised to and still under observation (-1 none)
    double _probeStart;
    double _failedKbps; // bitrate (kbps) of the most recent failed trial raise (0 none): only holding at it or higher counts as the link improving and resets the backoff
    _Atomic(double) _bracePending;  // braceFor: seconds requested, taken at the next update
    double _braceUntil;
    int _braceTier;     // highest tier allowed until _braceUntil
    NSUInteger _lastDropDepth;  // backlog at the last drop, for emergencyDepth
    int _recoverTo;     // tier the bitrate fell from, or the one below a tier just locked out (-1 none): up to it raises use recoverInterval
}

- (instancetype)initWithName:(NSString *)name tierKbps:(NSArray<NSNumber *> *)tierKbps startTier:(int)start key:(NSString *)key {
    if ((self = [super init])) {
        _name = [name copy];
        _key = [key copy];
        _tierKbps = [tierKbps copy];
        _tierCount = (int)tierKbps.count;
        _tier = MAX(0, MIN(start, _tierCount - 1));
        _ceiling = -1;
        _probeTier = -1;
        _lastDrop = -1e9;  // no drop yet: the wait between drops must not delay the first one
        _recoverTo = -1;
        _failedKbps = 0;
        _backoff = BackoffInitial();
        os_unfair_lock_lock(&gGuardLock);
        NSValue *saved = gGuards[key];
        os_unfair_lock_unlock(&gGuardLock);
        if (saved && _tierCount > 0) {
            Guard guard;
            [saved getValue:&guard size:sizeof guard];
            double topKbps = _tierKbps[0].doubleValue;
            // Only carry over backoff when this ladder actually reaches the bitrate that failed
            // A guard saved under slow recovery (backoff up to 600 s) is cut to the current mode's maximum
            if (guard.failedKbps > 0 && guard.failedKbps <= topKbps + 0.5) {
                _backoff = guard.backoff > 0 ? MIN(guard.backoff, BackoffMax()) : BackoffInitial();
                _failedKbps = guard.failedKbps;
            }
            double remaining = MIN(guard.remaining - (CFAbsoluteTimeGetCurrent() - guard.savedAt), BackoffMax());
            if (guard.ceilingKbps > 0 && remaining > 0 && topKbps > guard.ceilingKbps + 0.5) {
                int ceiling = _tierCount - 1;
                for (int i = 0; i < _tierCount; i++) {
                    if (_tierKbps[i].doubleValue <= guard.ceilingKbps + 0.5) {
                        ceiling = i;
                        break;
                    }
                }
                _ceiling = ceiling;
                _ceilingUntil = remaining;
                if (_ceiling > _tier) {
                    _tier = _ceiling;
                    BBLog(@"%@ adaptive bitrate: reusing the previous stream's result, starting at %.0f kbps, trying a higher tier in %.0f s", _name, self.kbps, remaining);
                }
            }
        }
    }
    return self;
}

- (void)dealloc {
    [self saveGuard];
}

- (void)saveGuard {
    BOOL blocking = _ceiling >= 0 && _ceiling < _tierCount && _clock < _ceilingUntil;
    Guard guard = {
        blocking ? _tierKbps[_ceiling].doubleValue : 0,
        blocking ? _ceilingUntil - _clock : 0,
        _backoff,
        _failedKbps,
        CFAbsoluteTimeGetCurrent(),
    };
    os_unfair_lock_lock(&gGuardLock);
    if (!gGuards) gGuards = [NSMutableDictionary dictionary];
    gGuards[_key] = [NSValue valueWithBytes:&guard objCType:@encode(Guard)];
    os_unfair_lock_unlock(&gGuardLock);
}

// Longest lockout: backoffCap applies outside slow recovery only (slow recovery has its own longer times)
- (double)backoffMax {
    double maximum = BackoffMax();
    return _backoffCap > 0 && !UseSlowRecovery() ? MIN(maximum, _backoffCap) : maximum;
}

- (double)kbps {
    return _tierKbps[_tier].doubleValue;
}

- (void)setTopTier:(int)topTier {
    _topTier = MAX(0, MIN(topTier, _tierCount - 1));
    if (_tier < _topTier) _tier = _topTier;
    // A recovery target above the new cap would later make tiers above it count as recovery once the cap is lifted
    if (_recoverTo >= 0 && _recoverTo < _topTier) _recoverTo = _topTier;
}

- (void)jumpToTier:(int)tier {
    _tier = MAX(_topTier, MIN(tier, _tierCount - 1));
    _calmSince = _clock;
    _probeTier = -1;
    _recoverTo = -1;
}

- (void)moveTo:(int)tier reason:(NSString *)reason {
    BBLog(@"%@ adaptive bitrate: %.0f → %.0f kbps (%@)", _name, self.kbps, _tierKbps[tier].doubleValue, reason);
    _tier = tier;
}

- (void)braceFor:(double)seconds {
    atomic_store(&_bracePending, seconds);
}

- (BOOL)updateWithDepth:(NSUInteger)depth seconds:(double)seconds {
    _clock += seconds;
    double brace = atomic_exchange(&_bracePending, 0.0);
    if (brace > 0) {
        _braceUntil = _clock + brace;
        _braceTier = MIN(_tier + 1, _tierCount - 1);
        _calmSince = _clock;
        if (_braceTier != _tier) {
            _probeTier = -1;
            [self moveTo:_braceTier reason:[NSString stringWithFormat:@"bracing for Bluetooth scanning for %.0f s", brace]];
            return YES;
        }
    }
    BOOL blocking = _ceiling >= 0 && _clock < _ceilingUntil;
    if (!blocking) _ceiling = -1;
    // Slow recovery may have just turned off (the Bluetooth LE pointer went away): a backoff or lockout from it (up to 600 s)
    // is cut to the normal maximum
    double backoffMax = [self backoffMax];
    if (_backoff > backoffMax) _backoff = backoffMax;
    if (blocking && _ceilingUntil - _clock > backoffMax) _ceilingUntil = _clock + backoffMax;
    if (depth > 0) _calmSince = _clock;
    double dropInterval = _dropInterval > 0 ? _dropInterval : kDropInterval;
    double sinceDrop = _clock - _lastDrop;
    // The last cut was not enough: the backlog is large and still growing, so do not sit out the rest of a long dropInterval
    BOOL emergency = _emergencyDepth > 0 && depth >= _emergencyDepth && depth > _lastDropDepth && sinceDrop >= 0.25;
    int drop = sinceDrop < dropInterval && !emergency ? 0 : depth >= kDropTwoDepth ? 2 : depth >= kDropDepth ? 1 : 0;
    if (drop && _tier < _tierCount - 1) {
        int tier = MIN(_tier + drop, _tierCount - 1);
        double fraction = drop == 2 ? _dropTwoFraction : _dropFraction;
        if (fraction > 0) {
            // By bitrate: the first tier at or below the fraction of the current bitrate, at least one tier down
            double target = self.kbps * fraction;
            tier = _tier + 1;
            while (tier < _tierCount - 1 && _tierKbps[tier].doubleValue > target + 0.5) tier++;
        }
        double probeFail = MAX(_probeFailInterval, ProbeFailSeconds());
        // Where to hurry back to: the tier the bitrate fell from held, unless it is the one being locked out below.
        // A second drop of the same fall keeps the first one's target
        if (_recoverTo < 0 || _tier < _recoverTo) _recoverTo = _tier;
        if (_probeTier >= 0 && tier > _probeTier && _clock - _probeStart < probeFail) {
            double failedKbps = _tierKbps[_probeTier].doubleValue;
            if (_failedKbps <= 0 || (_backoffPerTier && fabs(failedKbps - _failedKbps) > 0.5)) _backoff = BackoffInitial();
            _failedKbps = failedKbps;
            _ceiling = _probeTier + 1;
            _ceilingUntil = _clock + _backoff;
            if (_recoverTo < _ceiling) _recoverTo = _ceiling;
            BBLog(@"%@ adaptive bitrate: link cannot sustain %.0f kbps, not trying this tier again for %.0f s", _name, failedKbps, _backoff);
            _backoff = MIN(_backoff * 2, [self backoffMax]);
        }
        _probeTier = -1;
        _lastDrop = _clock;
        _lastDropDepth = depth;
        [self moveTo:tier reason:[NSString stringWithFormat:@"backlog %lu packets", (unsigned long)depth]];
        return YES;
    }
    if (_probeTier >= 0 && _clock - _probeStart >= ProbeHoldSeconds()) {
        // Failing at tier A, dropping lower, then settling at a tier below A does not show that A can hold, so do not reset (same as ldac_a2dp.c guard_after_abr)
        if (_failedKbps <= 0 || _tierKbps[_probeTier].doubleValue + 0.5 >= _failedKbps) {
            _backoff = BackoffInitial();
            _failedKbps = 0;
        }
        _probeTier = -1;
    }
    if (depth == 0 && _tier > _topTier) {
        int tier = _tier - 1;
        // Back toward the tier the bitrate fell from: quicker than a fresh probe, those tiers held before
        BOOL recovering = _recoverInterval > 0 && _recoverTo >= 0 && tier >= _recoverTo;
        if (!recovering) _recoverTo = -1;
        double raiseSeconds = RaiseSeconds(recovering ? _recoverInterval : _raiseInterval);
        if (_clock - _calmSince < raiseSeconds) return NO;
        if (_ceiling >= 0 && tier < _ceiling) return NO;
        if (_clock < _braceUntil && tier < _braceTier) return NO;
        _probeTier = tier;
        _probeStart = _clock;
        _calmSince = _clock;
        [self moveTo:tier reason:[NSString stringWithFormat:@"no backlog for %.0f s", raiseSeconds]];
        return YES;
    }
    return NO;
}

@end
