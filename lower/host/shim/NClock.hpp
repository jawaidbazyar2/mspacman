/* GSSquared CPU clock interface for a flat, zero-wait-state machine.
 * No video, slot or interrupt scheduler. */
#pragma once
#include <cstdint>

class NClock {
	static constexpr uint32_t interval = 1u << 29;
	uint64_t cycles = 0;
public:
	struct NoEvents {
		struct Event { uint64_t v; };
		Event next_event() const { return {UINT64_MAX}; }
	} c14m, vid, cpu;
	uint64_t get_cycles() const { return cycles; }
	uint64_t get_cycles_with_rem(uint32_t r) const { return cycles + (interval - r); }
	uint32_t begin_fast_cycles() const { return interval; }
	void commit_fast_cycles(uint32_t r) { cycles = get_cycles_with_rem(r); }
	uint32_t slow_tick_fast_cycles() { cycles += interval; return interval; }
	bool uses_phase0() const { return false; }
	void phase0_low() {}
	void phase0_high() { ++cycles; }
	void note_cached_read() {}
	bool batch_event_due() const { return false; }
};
