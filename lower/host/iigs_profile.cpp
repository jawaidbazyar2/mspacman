/* Zero-wait-state replay of the fixed-address IIgs host and game together.
 * py/iigs_profile.py supplies memory and checks the results. Count the
 * actual instructions between writes of the existing phase border colors.
 * Only the full emulator measures scanner timing and audio hardware. */
#include <cstdint>
#include <cstdio>
#include <memory>

#include "cpus/cpu_65816_impl.hpp"

namespace {
constexpr uint32_t BORDER = 0xE0C034;
constexpr uint32_t SOUNDCTL = 0xE0C03C;

struct ProfileBus final : MMU {
	NClock clock;
	cpu_state cpu{PROCESSOR_65816};
	uint8_t *mem, *regs, *waves;
	uint16_t addr = 0;
	uint8_t latch = 0;

	ProfileBus(uint8_t *ram, uint8_t *doc, uint8_t *wave_ram)
	    : MMU(1, 256), mem(ram), regs(doc), waves(wave_ram)
	{
		cpu.set_mmu(this);
		cpu.cpun = std::make_unique<CPU65816T<TraceDisabled>>(&clock);
		cpu.core = cpu.cpun.get();
		cpu.trace = false;
		cpu.E = 0;
		cpu.p = 4;
		cpu.pb = 2;
		cpu.pc = 0;
		cpu.halt = 0;
		cpu.irq_active = cpu.irq_asserted = cpu.rdy = cpu._reset_pending = false;
		mem[0xE0C02B] = 0xB8; // start in 50 Hz, slow CPU, shadowing off
		mem[0xE0C036] = 4;
		mem[0xE0C035] = 0xFF;
		mem[0xE100CA] = 7;
	}

	ReadRange get_read_range(uint32_t a) override
	{
		if (a >= 0x20000 && a < 0xE00000) {
			auto bank = a & 0xFF0000u;
			return {mem + bank, bank, 0x10000};
		}
		return {};
	}

	uint8_t &sound_byte()
	{
		uint16_t at = addr;
		if (mem[SOUNDCTL] & 0x20)
			++addr;
		return (mem[SOUNDCTL] & 0x40) ? waves[at] : regs[at & 255];
	}

	uint8_t read(uint32_t a) override
	{
		switch (a) {
		case 0xE1C019: return mem[a] ^= 0x80; // satisfy startup WaitVBL
		case 0xE0C03D: {
			uint8_t result = latch;
			latch = sound_byte();
			return result;
		}
		case 0xE0C03E: return addr & 255;
		case 0xE0C03F: return addr >> 8;
		default: return mem[a & 0xFFFFFF];
		}
	}

	void write(uint32_t a, uint8_t v) override
	{
		switch (a) {
		case 0xE0C03D: sound_byte() = v; return;
		case 0xE0C03E: addr = (addr & 0xFF00) | v; return;
		case 0xE0C03F: addr = (addr & 255) | (v << 8); return;
		}
		// Keep the assets, code in $05, ROM, replay stream and the
		// space beyond the video buffers read-only.
		if ((a >= 0x10000 && (a < 0x12000 || (a > 0x19E1F && a < 0x20000))) ||
		    (a >= 0x30000 && a < 0x40000) || (a >= 0x50000 && a < 0x64000) ||
		    (a >= 0x68000 && a < 0x6A000) || (a >= 0x70000 && a < 0xE00000) ||
		    a > 0xFFFFFF) {
			std::fprintf(stderr, "profile: unexpected write to $%06X\n", a);
			cpu.clock_stopped = true;
			return;
		}
		mem[a] = v;
	}
};
} // namespace

extern "C" ProfileBus *profile_create(uint8_t *mem, uint8_t *regs, uint8_t *waves)
{
	return new ProfileBus(mem, regs, waves);
}

extern "C" void profile_destroy(ProfileBus *bus) { delete bus; }

extern "C" int profile_frame(ProfileBus *bus, uint32_t loop, uint32_t *cycles)
{
	auto &cpu = bus->cpu;
	uint64_t start = bus->clock.get_cycles(), prev = start;
	// Fast replay skips the black wait phase. Attribute each loop's
	// initial input work to slot 0 until the first erase border write.
	bus->mem[BORDER] = 0;
	do {
		uint8_t phase = bus->mem[BORDER] & 15;
		cpu.cpun->execute_next(&cpu);
		auto now = bus->clock.get_cycles();
		cycles[phase] += static_cast<uint32_t>(now - prev);
		prev = now;
		if (cpu.clock_stopped || now - start > 20000000) {
			std::fprintf(stderr, "profile: stalled at $%02X/%04X\n", cpu.pb, cpu.pc);
			return 0;
		}
	} while (((uint32_t(cpu.pb) << 16) | cpu.pc) != loop);
	return 1;
}
