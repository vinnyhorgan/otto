/*
 otto.cpp — the otto runtime.

 Copyright (C) 2026 Vinny Horgan.

 This is the single hand-written source file of Otto. Everything under
 core/mednafen/ is UNMODIFIED mednafen 1.32.1 source (the accuracy-focused
 "pce" module and the framework files it needs). This file provides:

   1. A shim implementing the small slice of the mednafen framework the PCE
      core links against (settings, paths, logging, cheat/savestate stubs).
   2. Link-time stubs for mednafen subsystems Otto does not have: otto is a
      CARTRIDGE-ONLY console by design (no CD drive), but the unmodified
      core still references those symbols, so they exist as inert stubs.
   3. The Otto core wrapper: load a ROM from memory, run one frame, expose
      framebuffer / audio / input as flat buffers.
   4. A native headless harness (main): run N frames, dump PPM frames + WAV.
   5. The Emscripten C API for the browser runtime.

 Licensed under the GNU GPL v2 (see LICENSE), like the mednafen core it
 builds on. This program comes with ABSOLUTELY NO WARRANTY.
*/

// mednafen headers must come before any standard headers (types.h include-order rule)
#include <mednafen/mednafen.h>
#include <mednafen/debug.h>
#include <mednafen/general.h>
#include <mednafen/state.h>
#include <mednafen/movie.h>
#include <mednafen/netplay.h>
#include <mednafen/state-driver.h>
#include <mednafen/netplay-driver.h>
#include <mednafen/mempatcher.h>
#include <mednafen/player.h>
#include <mednafen/video.h>
#include <mednafen/MemoryStream.h>
#include <mednafen/FileStream.h>
#include <mednafen/cdrom/CDInterface.h>
#include <mednafen/cdrom/scsicd.h>
#include <mednafen/hw_sound/pce_psg/pce_psg.h>
#include <mednafen/pce/pce.h>
#include <mednafen/pce/pcecd.h>

#include <map>
#include <memory>
#include <string>
#include <vector>

#ifdef __EMSCRIPTEN__
#include <emscripten.h>
#endif

using namespace Mednafen;

// ============================================================================
// 1. Framework shim
// ============================================================================

namespace Mednafen
{

NativeVFS NVFS;
MDFNGI* MDFNGameInfo = nullptr;

// ---- logging --------------------------------------------------------------

void MDFN_printf(const char* format, ...) noexcept
{
 va_list ap;
 va_start(ap, format);
 vfprintf(stdout, format, ap);
 va_end(ap);
}

void MDFN_indent(int indent)
{
}

void MDFN_Notify(MDFN_NoticeType t, const char* format, ...) noexcept
{
 va_list ap;
 va_start(ap, format);
 fprintf(stderr, "[otto notice %d] ", (int)t);
 vfprintf(stderr, format, ap);
 fprintf(stderr, "\n");
 va_end(ap);
}

// ---- settings -------------------------------------------------------------
// Defaults lifted from the PCESettings table in core/mednafen/pce/pce.cpp.
// Unknown keys abort loudly so we notice new dependencies instead of
// silently misconfiguring the core.

static const std::map<std::string, std::string>& SettingsTable()
{
 static const std::map<std::string, std::string> tbl =
 {
  { "pce.slstart",             "4" },
  { "pce.slend",               "235" },
  { "pce.h_overscan",          "0" },
  { "pce.mouse_sensitivity",   "0.50" },
  { "pce.disable_softreset",   "0" },
  { "pce.disable_bram_hucard", "0" },
  // otto IS a SuperGrafx (see SPEC.md): dual VDC + VPC + 32KB work RAM,
  // always, for every cart. base-PCE software runs as it did on real SGX.
  { "pce.forcesgx",            "1" },
  { "pce.nospritelimit",       "0" },
  { "pce.input.multitap",      "1" },
  { "pce.arcadecard",          "1" },
  { "pce.resamp_quality",      "3" },
  { "pce.resamp_rate_error",   "0.0000009" },
  { "pce.vramsize",            "32768" },
  // Settings on code paths otto never takes (CD audio mixing, state
  // compression, VFS safety checks). They are here so that a path we
  // failed to anticipate degrades into a default instead of abort()ing —
  // which, in wasm, would kill the module outright.
  { "pce.cdpsgvolume",         "100" },
  { "pce.cddavolume",          "100" },
  { "pce.adpcmvolume",         "100" },
  { "pce.adpcmextraprec",      "0" },
  { "pce.disable_bram_cd",     "0" },
  { "filesys.state_comp_level", "6" },
  { "filesys.untrusted_fip_check", "1" },
 };
 return tbl;
}

static std::string GetSettingRaw(const char* name)
{
 auto it = SettingsTable().find(name);
 if(it == SettingsTable().end())
 {
  fprintf(stderr, "[otto] FATAL: core requested unknown setting \"%s\"\n", name);
  abort();
 }
 return it->second;
}

uint64 MDFN_GetSettingUI(const char* name) { return strtoull(GetSettingRaw(name).c_str(), nullptr, 0); }
int64 MDFN_GetSettingI(const char* name)
{
 // pce.psgrevision is an enum setting whose default, "match", selects the
 // PSG die revision from the detected system type inside the core.
 if(!strcmp(name, "pce.psgrevision"))
  return PCE_PSG::_REVISION_COUNT;
 return strtoll(GetSettingRaw(name).c_str(), nullptr, 0);
}
double MDFN_GetSettingF(const char* name) { return strtod(GetSettingRaw(name).c_str(), nullptr); }
bool MDFN_GetSettingB(const char* name) { return strtoull(GetSettingRaw(name).c_str(), nullptr, 0) != 0; }
std::string MDFN_GetSettingS(const char* name) { return GetSettingRaw(name); }

uint64 MDFN_GetSettingUI(const std::string& name) { return MDFN_GetSettingUI(name.c_str()); }
int64 MDFN_GetSettingI(const std::string& name) { return MDFN_GetSettingI(name.c_str()); }
double MDFN_GetSettingF(const std::string& name) { return MDFN_GetSettingF(name.c_str()); }
bool MDFN_GetSettingB(const std::string& name) { return MDFN_GetSettingB(name.c_str()); }
std::string MDFN_GetSettingS(const std::string& name) { return MDFN_GetSettingS(name.c_str()); }

// ---- paths / NV file dumping ----------------------------------------------
// All battery-backed saves land in the current directory (browser: MEMFS,
// mirrored to IndexedDB by the JS side later) as <rombase>.<ext>.

static std::string otto_fbase = "otto";

std::string MDFN_MakeFName(MakeFName_Type type, int id1, const char* cd1)
{
 switch(type)
 {
  case MDFNMKF_SAV:
	return otto_fbase + "." + (cd1 ? cd1 : "sav");

  case MDFNMKF_FIRMWARE:	// never reached: otto loads no firmware (cartridge-only)
	return cd1 ? std::string(cd1) : std::string("");

  default:
	return otto_fbase + ".dat";
 }
}

bool MDFN_DumpToFile(const std::string& path, const void* data, const uint64 length, bool throw_on_error)
{
 try
 {
  FileStream fp(path, FileStream::MODE_WRITE_INPLACE);
  fp.write(data, length);
  fp.truncate(fp.tell());
  fp.close();
 }
 catch(std::exception& e)
 {
  if(throw_on_error)
   throw;
  fprintf(stderr, "[otto] save dump failed: %s\n", e.what());
  return false;
 }
 return true;
}

bool MDFN_DumpToFile(const std::string& path, const std::vector<PtrLengthPair>& pearpairs, bool throw_on_error)
{
 try
 {
  FileStream fp(path, FileStream::MODE_WRITE_INPLACE);
  for(auto const& plp : pearpairs)
   fp.write(plp.GetData(), plp.GetLength());
  fp.truncate(fp.tell());
  fp.close();
 }
 catch(std::exception& e)
 {
  if(throw_on_error)
   throw;
  fprintf(stderr, "[otto] save dump failed: %s\n", e.what());
  return false;
 }
 return true;
}

// ---- save states -----------------------------------------------------------
// The real mednafen serialization (state.cpp) is compiled in; these are the
// frontend hooks it links against. Movie recording and netplay do not exist
// in otto, so their hooks are inert.

int MDFNnetplay = 0;
void NetplaySendState(void) { }
bool MDFNMOV_IsRecording(void) noexcept { return false; }
void MDFNMOV_RecordState(void) noexcept { }
void MDFNI_SelectMovie(int w) { }
void MDFND_SetStateStatus(StateStatusStruct* status) noexcept { }
void MDFND_NetplayText(const char* text, bool NetEcho) { }

// mednafen.cpp's version also serializes removable-media status; otto has
// no removable media, so the game's own StateAction is the whole state.
void MDFN_StateAction(StateMem* sm, const unsigned load, const bool data_only)
{
 MDFNGameInfo->StateAction(sm, load, data_only);
}

// ---- driver-side output ----------------------------------------------------

void MDFND_OutputNotice(MDFN_NoticeType t, const char* s) noexcept
{
 fprintf(stderr, "[otto notice %d] %s\n", (int)t, s);
}

// ---- inert framework pieces referenced by the core's (unreachable) disc
// ---- load path; otto is cartridge-only, so these can never execute --------

uint8 CDInterface::ReadSectors(uint8* buf, int32 lba, uint32 sector_count)
{
 return 0;
}

void SCSICD_SetDisc(bool tray_open, CDInterface* cdif, bool no_emu_side_effects)
{
}

void SCSICD_SetLog(void (*logfunc)(const char*, const char*, ...))
{
}

MDFNFILE::MDFNFILE(VirtualFS* vfs, const std::string& path, const std::vector<FileExtensionSpecStruct>& known_ext, const char* purpose, int* monocomp_double_ext)
{
 throw MDFN_Error(0, "otto is a cartridge-only console.");
}

MDFNFILE::~MDFNFILE()
{
}

// ---- cheats (stubbed) ------------------------------------------------------

std::vector<SUBCHEAT> SubCheats[8];
bool SubCheatsOn = false;

void MDFNMP_Init(uint32 ps, uint32 numpages) { }
void MDFNMP_AddRAM(uint32 size, uint32 address, uint8* RAM, bool use_in_search) { }
void MDFNMP_RegSearchable(uint32 addr, uint32 size) { }
void MDFNMP_Kill(void) { }
void MDFNMP_InstallReadPatches(void) { }
void MDFNMP_RemoveReadPatches(void) { }
void MDFNMP_ApplyPeriodicCheats(void) { }

// ---- mid-frame sync (no-op: Otto polls input once per frame for now) -------

void MDFN_MidSync(EmulateSpecStruct* espec, const unsigned flags)
{
}

void MDFN_MidLineUpdate(EmulateSpecStruct* espec, int y)
{
}

// ---- HES player screen (stubbed; Otto loads HuCards, not HES rips) ---------

void Player_Init(int tsongs, const std::string& album, const std::string& artist, const std::string& copyright, const std::vector<std::string>& snames, bool override_gi)
{
}

void Player_Draw(MDFN_Surface* surface, MDFN_Rect* dr, int CurrentSong, int16* samples, int32 sampcount)
{
}

}	// namespace Mednafen

// ============================================================================
// 2. CD-ROM subsystem stubs (otto is cartridge-only; PCE_IsCD stays false)
// ============================================================================

namespace MDFN_IEN_PCE
{

static const int32 CD_EVENT_NEVER = 0x40000000;

uint32 PCECD_GetRegister(const unsigned int id, char* special, const uint32 special_len) { return 0; }
void PCECD_SetRegister(const unsigned int id, const uint32 value) { }
int32 PCECD_Run(uint32 in_timestamp) { return CD_EVENT_NEVER; }
void PCECD_ResetTS(uint32 ts_base) { }
void PCECD_ProcessADPCMBuffer(const uint32 rsc) { }
void PCECD_Init(const PCECD_Settings* settings, void (*irqcb)(bool), double master_clock, int32* adbuf, int32* hrbuf_l, int32* hrbuf_r) { }
bool PCECD_SetSettings(const PCECD_Settings* settings) { return false; }
void PCECD_Close(void) { }
int32 PCECD_Power(uint32 timestamp) { return CD_EVENT_NEVER; }
uint8 PCECD_Read(uint32 timestamp, uint32 A, int32& next_event, const bool PeekMode) { next_event = CD_EVENT_NEVER; return 0xFF; }
int32 PCECD_Write(uint32 timestamp, uint32 A, uint8 data) { return CD_EVENT_NEVER; }
bool PCECD_IsBRAMEnabled(void) { return false; }
void PCECD_StateAction(StateMem* sm, const unsigned load, const bool data_only) { }
void ADPCM_PeekRAM(uint32 Address, uint32 Length, uint8* Buffer) { }
void ADPCM_PokeRAM(uint32 Address, uint32 Length, const uint8* Buffer) { }

}	// namespace MDFN_IEN_PCE

// ============================================================================
// 3. Otto core wrapper
// ============================================================================

// pce.cpp defines EmulatedPCE at global scope (with `using namespace Mednafen` active).
MDFN_HIDE extern const Mednafen::MDFNGI EmulatedPCE;

// OwlResampler's runtime CPU dispatch; 0 = scalar paths everywhere, which keeps
// native and wasm builds bit-identical (our cross-build determinism oracle).
extern "C" int cputest_get_flags(void) { return 0; }

// Breakpoint latch (read-and-cleared by the frontend). Defined here because
// LoadROM resets it; the debugger exports that use it are further down.
static bool dbg_bp_hit = false;
static uint32 dbg_bp_pc = 0;

namespace Otto
{

enum { SOUND_BUF_MAX = 65536 };

static std::unique_ptr<MDFNGI> GameInfo;	// mutable copy; Load() writes fps/nominal dims into it
static std::unique_ptr<MDFN_Surface> Surface;
static std::vector<int32> LineWidths;
static std::vector<int16> SoundBuf;
static uint8 InputBuf[5][2];		// 5 ports x 2 bytes (gamepad bitfield)
static double SoundRate = 48000.0;
static bool Loaded = false;
static bool FormatSet = false;
// Loaded means "safe to run"; NeedsClose means "the core still holds a
// machine that must be torn down". A frame that throws clears the first but
// not the second — skipping CloseGame() there leaks the ROM, the VDCs and the
// resamplers, and never flushes save memory.
static bool NeedsClose = false;
static uint64 FramesRun = 0;	// 0 means the CPU's event handler is not installed yet

static EmulateSpecStruct Espec;

// Gamepad bit order (must match PCE_GamepadIDII in pce/input/gamepad.cpp):
//  0:I 1:II 2:Select 3:Run 4:Up 5:Right 6:Down 7:Left 8:III 9:IV 10:V 11:VI 12:mode(6-button)

// The otto cartridge (see SPEC.md): a raw HuCard ROM image, 8 KB to 4 MB.
// Nothing else loads. Everything here is checked BEFORE the core sees the
// data, because the core's failure modes for malformed images are CPU traps
// and abort()s, neither of which is survivable in wasm.
enum : size_t { OTTO_CART_MIN = 8192, OTTO_CART_MAX = 4 * 1024 * 1024 };

static bool ValidateCart(const uint8* data, size_t size, std::string* why)
{
 // A file whose size is exactly 512 (or any multiple-of-512 remainder of 0)
 // is read by the core as a bare copier header wrapping an empty ROM, which
 // ends in a division by zero. Bound the size first and it cannot happen.
 if(size < OTTO_CART_MIN)
 {
  *why = "cartridge too small (otto carts are at least 8 KB)";
  return false;
 }

 if(size > OTTO_CART_MAX)
 {
  *why = "cartridge too large (otto carts are at most 4 MB)";
  return false;
 }

 // Two size ranges inside 8 KB..4 MB that the HuCard loader mishandles
 // SILENTLY. Refusing them is the only way "the cart loaded" can mean "the
 // cart is intact". Kept in step with cartComplaint() in web/index.html.
 {
  const uint64 m_len = (size + 8191) & ~(uint64)8191;

  // huc.cpp only installs the SF2 bank register at 2 MB; below that the ROM
  // is mapped into 128 banks and nothing above 1 MB is addressable.
  if(m_len > 0x100000 && m_len < 0x200000)
  {
   *why = "cartridge is between 1 MB and 2 MB, where the mapper cannot reach the upper half";
   return false;
  }

  // huc.cpp rounds this window DOWN to the real SF2 size (2.5 MB) and then
  // reads only that much, dropping the tail without an error.
  if(size > 2621440 && m_len < 3145728)
  {
   *why = "cartridge is between 2.5 MB and 3 MB, where the loader would truncate it";
   return false;
  }
 }

 // HES music rips drive the core down its CD-audio path, which otto — being
 // cartridge-only — has neither the hardware nor the settings for.
 if(size >= 4 && !memcmp(data, "HESM", 4))
 {
  *why = "this is a HES music rip, not a cartridge";
  return false;
 }

 // .otto is a distribution container (FORMAT.md); the browser unwraps it
 // before we ever see it. Emulating the compressed bytes would "work" and
 // produce nonsense, so say what it is instead.
 if(size >= 4 && !memcmp(data, "OTTO", 4))
 {
  *why = "this is a .otto container, not a raw cartridge image";
  return false;
 }

 return true;
}

static bool LoadROM(const uint8* data, size_t size, const char* fbase_hint)
{
 try
 {
  std::string why;

  if(!ValidateCart(data, size, &why))
  {
   fprintf(stderr, "[otto] refused: %s\n", why.c_str());
   return false;
  }

  if(NeedsClose)
  {
   if(GameInfo->CloseGame)
    GameInfo->CloseGame();
   Loaded = false;
   NeedsClose = false;
  }

  otto_fbase = fbase_hint ? fbase_hint : "otto";

  std::unique_ptr<MemoryStream> ms(new MemoryStream(size, true));
  memcpy(ms->map(), data, size);

  GameInfo.reset(new MDFNGI(EmulatedPCE));
  MDFNGameInfo = GameInfo.get();
  MDFNDBG_Init();		// clear debugger address-space/register tables

  GameFile gf =
  {
   &NVFS,		// vfs
   ".",			// dir
   otto_fbase + ".pce",	// orig_fname
   ms.get(),		// stream
   "pce",		// ext
   otto_fbase,		// fbase
   { &NVFS, ".", otto_fbase }	// outside
  };

  GameInfo->Load(&gf);
  MDFNDBG_PostGameLoad();	// wire the tables onto GameInfo->Debugger

  // Fixed pixel format: RGBA byte order in memory (little-endian ABGR32),
  // which uploads straight into a canvas/WebGL texture. Geometry comes from
  // the core's own MDFNGI (pce: 1365x270 — full dot-clock resolution).
  Surface.reset(new MDFN_Surface(nullptr, EmulatedPCE.fb_width, EmulatedPCE.fb_height, EmulatedPCE.fb_width, MDFN_PixelFormat::ABGR32_8888));
  LineWidths.assign(EmulatedPCE.fb_height, 0);
  SoundBuf.assign(SOUND_BUF_MAX * 2, 0);
  memset(InputBuf, 0, sizeof(InputBuf));

  GameInfo->SetInput(0, "gamepad", InputBuf[0]);
  GameInfo->SetInput(1, "gamepad", InputBuf[1]);

  FormatSet = false;
  FramesRun = 0;
  dbg_bp_hit = false;		// a hit latched by the previous cart is not ours
  dbg_bp_pc = 0;
  Loaded = true;
  NeedsClose = true;
 }
 catch(std::exception& e)
 {
  fprintf(stderr, "[otto] load failed: %s\n", e.what());
  Loaded = false;	// the core tore itself down; do not pretend otherwise
  NeedsClose = false;
  return false;
 }
 return true;
}

static void RunFrame(uint32 buttons, bool skip)
{
 if(!Loaded)
  return;

 InputBuf[0][0] = buttons & 0xFF;
 InputBuf[0][1] = (buttons >> 8) & 0x1F;

 Espec = EmulateSpecStruct();
 Espec.surface = Surface.get();
 Espec.LineWidths = LineWidths.data();
 Espec.skip = skip;
 Espec.SoundBuf = SoundBuf.data();
 Espec.SoundBufMaxSize = SOUND_BUF_MAX;
 Espec.SoundRate = SoundRate;
 Espec.VideoFormatChanged = !FormatSet;
 Espec.SoundFormatChanged = !FormatSet;
 FormatSet = true;

 GameInfo->Emulate(&Espec);
 FramesRun++;
}

static void CloseROM(void)
{
 Loaded = false;
 if(NeedsClose && GameInfo && GameInfo->CloseGame)
  GameInfo->CloseGame();	// flushes BRAM/backup memory to the VFS
 NeedsClose = false;
}

// ---- save states: full machine snapshots via mednafen's SM format ----------

static bool SaveState(std::vector<uint8>& out)
{
 if(!Loaded)
  return false;
 try
 {
  // NOT MemoryStream(65536, -1): that form pre-sizes the buffer to 64 KB
  // WITHOUT zeroing it, so a state smaller than that would hand uninitialized
  // heap to the frontend (which writes it straight to IndexedDB).
  MemoryStream ms(65536);
  MDFNSS_SaveSM(&ms);
  ms.truncate(ms.tell());
  out.assign(ms.map(), ms.map() + ms.size());
 }
 catch(std::exception& e)
 {
  fprintf(stderr, "[otto] state save failed: %s\n", e.what());
  return false;
 }
 return true;
}

static bool LoadState(const uint8* data, size_t size)
{
 if(!Loaded)
  return false;
 try
 {
  MemoryStream ms(size, true);
  memcpy(ms.map(), data, size);
  MDFNSS_LoadSM(&ms);
 }
 catch(std::exception& e)
 {
  fprintf(stderr, "[otto] state load failed: %s\n", e.what());
  return false;
 }
 return true;
}

}	// namespace Otto

// ============================================================================
// 4. Native headless harness
// ============================================================================

// FNV-1a over the visible region (per-line widths) of the current frame.
static uint32 VisibleHash(void)
{
 const auto& dr = Otto::Espec.DisplayRect;
 uint32 h = 2166136261u;
 for(int y = dr.y; y < dr.y + dr.h; y++)
 {
  const int lw = (Otto::Espec.LineWidths[y] > 0) ? Otto::Espec.LineWidths[y] : dr.w;
  const uint8* p = (const uint8*)(Otto::Surface->pixels + (size_t)y * Otto::Surface->pitchinpix + dr.x);
  for(int i = 0; i < lw * 4; i++)
   h = (h ^ p[i]) * 16777619u;
 }
 return h;
}

#ifndef __EMSCRIPTEN__

static void WritePPM(const char* path, const Mednafen::EmulateSpecStruct& es)
{
 // Lines can have different widths (the PCE switches dot clock mid-frame),
 // so scale every line to a fixed 1024px with nearest sampling.
 const int OUT_W = 1024;
 const auto& dr = es.DisplayRect;

 FILE* fp = fopen(path, "wb");
 if(!fp)
  return;
 fprintf(fp, "P6\n%d %d\n255\n", OUT_W, dr.h);

 std::vector<uint8> row(OUT_W * 3);
 for(int y = dr.y; y < dr.y + dr.h; y++)
 {
  const int lw = (es.LineWidths[y] > 0) ? es.LineWidths[y] : dr.w;
  const uint32* src = es.surface->pixels + y * es.surface->pitchinpix + dr.x;

  for(int x = 0; x < OUT_W; x++)
  {
   const uint32 px = src[(uint64)x * lw / OUT_W];
   row[x * 3 + 0] = px & 0xFF;		// R (ABGR32: R in low byte)
   row[x * 3 + 1] = (px >> 8) & 0xFF;	// G
   row[x * 3 + 2] = (px >> 16) & 0xFF;	// B
  }
  fwrite(row.data(), 1, row.size(), fp);
 }
 fclose(fp);
}

static void WriteWAV(const char* path, const std::vector<int16>& samples, uint32 rate)
{
 FILE* fp = fopen(path, "wb");
 if(!fp)
  return;

 const uint32 data_size = (uint32)(samples.size() * sizeof(int16));
 const uint32 riff_size = 36 + data_size;
 const uint16 channels = 2, bits = 16;
 const uint32 byte_rate = rate * channels * (bits / 8);
 const uint16 block_align = channels * (bits / 8);
 const uint16 fmt_pcm = 1;
 const uint32 fmt_size = 16;

 fwrite("RIFF", 1, 4, fp); fwrite(&riff_size, 4, 1, fp);
 fwrite("WAVE", 1, 4, fp);
 fwrite("fmt ", 1, 4, fp); fwrite(&fmt_size, 4, 1, fp);
 fwrite(&fmt_pcm, 2, 1, fp); fwrite(&channels, 2, 1, fp);
 fwrite(&rate, 4, 1, fp); fwrite(&byte_rate, 4, 1, fp);
 fwrite(&block_align, 2, 1, fp); fwrite(&bits, 2, 1, fp);
 fwrite("data", 1, 4, fp); fwrite(&data_size, 4, 1, fp);
 fwrite(samples.data(), 1, data_size, fp);
 fclose(fp);
}

int main(int argc, char** argv)
{
 if(argc < 2)
 {
  fprintf(stderr, "usage: %s <rom.pce> [frames=300] [dump_every=60] [outdir=.] [statetest]\n", argv[0]);
  fprintf(stderr, "  statetest: run <frames>, snapshot, run 100 more, restore, run 100 again —\n");
  fprintf(stderr, "             the two continuations must hash identically\n");
  return 1;
 }
 const char* rom_path = argv[1];
 const int frames = (argc > 2) ? atoi(argv[2]) : 300;
 const int dump_every = (argc > 3) ? atoi(argv[3]) : 60;
 const std::string outdir = (argc > 4) ? argv[4] : ".";
 const bool statetest = (argc > 5) && !strcmp(argv[5], "statetest");

 std::vector<uint8> rom;
 {
  FILE* fp = fopen(rom_path, "rb");
  if(!fp)
  {
   fprintf(stderr, "cannot open %s\n", rom_path);
   return 1;
  }
  fseek(fp, 0, SEEK_END);
  rom.resize(ftell(fp));
  fseek(fp, 0, SEEK_SET);
  if(fread(rom.data(), 1, rom.size(), fp) != rom.size())
  {
   fprintf(stderr, "short read on %s\n", rom_path);
   fclose(fp);
   return 1;
  }
  fclose(fp);
 }

 // per-game file base = ROM basename without extension
 std::string fbase = rom_path;
 {
  size_t slash = fbase.find_last_of('/');
  if(slash != std::string::npos)
   fbase.erase(0, slash + 1);
  size_t dot = fbase.find_last_of('.');
  if(dot != std::string::npos && dot > 0)
   fbase.erase(dot);
 }

 if(!Otto::LoadROM(rom.data(), rom.size(), fbase.c_str()))
  return 1;

 if(statetest)
 {
  for(int f = 0; f < frames; f++)
   Otto::RunFrame(0, false);

  std::vector<uint8> snap;
  if(!Otto::SaveState(snap))
  {
   fprintf(stderr, "[otto] statetest: save failed\n");
   return 1;
  }

  for(int f = 0; f < 100; f++)
   Otto::RunFrame(0, false);
  const uint32 hash_a = VisibleHash();

  if(!Otto::LoadState(snap.data(), snap.size()))
  {
   fprintf(stderr, "[otto] statetest: load failed\n");
   return 1;
  }

  for(int f = 0; f < 100; f++)
   Otto::RunFrame(0, false);
  const uint32 hash_b = VisibleHash();

  printf("[otto] statetest: state=%zu bytes, continuation A=%08x B=%08x -> %s\n",
         snap.size(), hash_a, hash_b, (hash_a == hash_b) ? "PASS" : "FAIL");
  Otto::CloseROM();
  return (hash_a == hash_b) ? 0 : 1;
 }

 std::vector<int16> all_audio;
 uint64 total_cycles = 0;

 for(int f = 0; f < frames; f++)
 {
  Otto::RunFrame(0, false);
  total_cycles += Otto::Espec.MasterCycles;

  all_audio.insert(all_audio.end(), Otto::SoundBuf.begin(), Otto::SoundBuf.begin() + Otto::Espec.SoundBufSize * 2);

  if(dump_every > 0 && (f % dump_every) == 0)
  {
   char path[1024];
   snprintf(path, sizeof(path), "%s/frame_%05d.ppm", outdir.c_str(), f);
   WritePPM(path, Otto::Espec);
  }
 }

 const auto& dr = Otto::Espec.DisplayRect;

 // The cross-build determinism oracle. `./test.sh oracle` runs the wasm
 // build through the same function and requires the same answer.
 printf("\n[otto] framebuffer fnv1a: %08x\n", VisibleHash());

 printf("[otto] ran %d frames, %llu master cycles (%.2f fps nominal)\n", frames, (unsigned long long)total_cycles, (double)Otto::GameInfo->fps / 65536 / 256);
 // LineWidths is null until a frame has actually run (`frames` may be 0)
 printf("[otto] DisplayRect: x=%d y=%d w=%d h=%d, first LineWidth=%d, sound frames/emuframe=%d\n",
        dr.x, dr.y, dr.w, dr.h,
        Otto::Espec.LineWidths ? Otto::Espec.LineWidths[dr.y] : -1, Otto::Espec.SoundBufSize);

 WriteWAV((outdir + "/audio.wav").c_str(), all_audio, (uint32)Otto::SoundRate);
 Otto::CloseROM();
 return 0;
}

#endif	// !__EMSCRIPTEN__

// ============================================================================
// 5. Emscripten C API
// ============================================================================

#ifdef __EMSCRIPTEN__

extern "C"
{

EMSCRIPTEN_KEEPALIVE int otto_load_rom(const uint8_t* data, int size, double sound_rate, const char* name)
{
 // name (may be null) becomes the base for per-game files: "<name>.sav" etc.
 // Sanitized here so the JS side can pass a raw ROM filename.
 std::string base = (name && *name) ? name : "otto";
 for(auto& c : base)
  if(!isalnum((unsigned char)c) && c != '.' && c != '-' && c != '_')
   c = '_';

 // A null pointer is not an empty cart: without this, wasm happily memcpy'd
 // from address 0 and reported success, running the module's own memory.
 if(!data || size <= 0)
  return 0;

 // The frontend hardcodes 48000; anything wild would reach the resampler's
 // allocator inside the first frame, i.e. long after this call returned.
 if(!(sound_rate >= 8000.0 && sound_rate <= 192000.0))
  sound_rate = 48000.0;

 if(!Otto::LoadROM(data, (size_t)size, base.c_str()))
  return 0;                     // refused: leave the previous game's rate alone

 Otto::SoundRate = sound_rate;
 return 1;
}

// An exception escaping into wasm is an unrecoverable module abort, so the
// frame loop — the one export called 60 times a second — swallows and stops
// instead. A machine that has thrown is not a machine we can keep running.
EMSCRIPTEN_KEEPALIVE void otto_run_frame(uint32_t buttons, int skip)
{
 try
 {
  Otto::RunFrame(buttons, skip != 0);
 }
 catch(std::exception& e)
 {
  // The machine is gone, but the core still owns it: leave NeedsClose set so
  // the next load tears it down properly instead of leaking the ROM, the two
  // VDCs and the resamplers, and losing whatever was in save memory.
  fprintf(stderr, "[otto] emulation stopped: %s\n", e.what());
  Otto::Loaded = false;
 }
}

// Is there still a machine to run? The frontend polls this so a core that
// died mid-frame surfaces as a message instead of a frozen picture over a
// looping fragment of audio.
EMSCRIPTEN_KEEPALIVE int otto_alive(void) { return Otto::Loaded ? 1 : 0; }

EMSCRIPTEN_KEEPALIVE void otto_close(void) { Otto::CloseROM(); }

// ---- inert iconv -----------------------------------------------------------
// pce/debug.cpp uses iconv only to pretty-print Shift-JIS glyphs when logging
// CD BIOS font calls — a path otto (cartridge-only) can never take. musl's
// real iconv drags ~100KB of character tables into the wasm; these stubs
// override libc at link time and simply report "no conversion available".

extern "C" {
 typedef void* otto_iconv_t;
 otto_iconv_t iconv_open(const char* to, const char* from) { return (otto_iconv_t)-1; }
 size_t iconv(otto_iconv_t cd, char** inbuf, size_t* inleft, char** outbuf, size_t* outleft) { return (size_t)-1; }
 int iconv_close(otto_iconv_t cd) { return 0; }
}

// ---- the eyes: debugger access ---------------------------------------------
// Thin C exports over mednafen's pce debugger (core/mednafen/pce/debug.cpp,
// compiled in via -DWANT_DEBUGGER; bit-identical emulation, hooks dormant
// until used). Pausing is frame-grained and lives in the frontend: it simply
// stops calling otto_run_frame. Breakpoints trap exactly (the per-instruction
// callback records the PC) and surface at the end of the frame.

// All access goes through the DebuggerInfoStruct function pointers the core
// registers on the game info (avoids reaching for hidden-visibility symbols).
//
// EVERY export below must survive being called with no cartridge loaded: the
// eyes panel is reachable before a ROM is chosen, and a null GameInfo deref
// is a wasm trap that kills the module for the rest of the session.
static bool DbgReady(void)
{
 return Otto::Loaded && Otto::GameInfo && Otto::GameInfo->Debugger;
}

// Stepping additionally needs a frame to have run. HuC6280's event handler is
// a raw member that only VCE::RunPartial() ever installs, i.e. only Emulate()
// does — so Run(StepMode) on a machine that has never emulated a frame calls
// through a null pointer, and on the SECOND cart it stores through the new
// VCE's uninitialised scanline pointer, which wasm does not even trap.
static bool DbgSteppable(void)
{
 return DbgReady() && Otto::FramesRun > 0;
}

// Address spaces: "cpu" (16-bit logical), "physical" (21-bit), "ram",
// "pram" (VCE palette), "vram0"/"sat0" (+"vram1"/"sat1" on the 2nd VDC).
// The largest view the eyes ever ask for is a VDC's 64 KB of VRAM.
enum : uint32 { DBG_READ_MAX = 65536 };

EMSCRIPTEN_KEEPALIVE void otto_dbg_read(const char* space, uint32 addr, uint32 len, uint8* buf)
{
 // len is written into the caller's buffer verbatim by every address-space
 // handler (they mask the ADDRESS, not the length), so an oversized request
 // walks straight off the end of the allocation with nothing to trap it.
 if(!buf || len > DBG_READ_MAX)
  return;

 if(!DbgReady() || !Otto::GameInfo->Debugger->AddressSpaces)
 {
  memset(buf, 0, len);
  return;
 }

 for(const auto& as : *Otto::GameInfo->Debugger->AddressSpaces)
  if(as.name == space)
  {
   as.GetAddressSpaceBytes(as.name.c_str(), addr, len, buf);
   return;
  }

 memset(buf, 0, len);	// unknown space: defined output, not stale garbage
}

// Registers: 0:PC 1:A 2:X 3:Y 4:SP 5:P 6-13:MPR0-7 (HuC6280::GSREG_*,
// resolved through the "CPU" register group).
EMSCRIPTEN_KEEPALIVE uint32 otto_dbg_reg(uint32 id)
{
 if(!DbgReady() || !Otto::GameInfo->Debugger->RegGroups ||
    Otto::GameInfo->Debugger->RegGroups->empty())
  return 0;

 return (*Otto::GameInfo->Debugger->RegGroups)[0]->GetRegister(id, NULL, 0);
}

// Disassemble one instruction at logical address A into buf (>= 256 bytes);
// returns the address of the next instruction.
EMSCRIPTEN_KEEPALIVE uint32 otto_dbg_disasm(uint32 A, char* buf)
{
 if(!DbgReady())
 {
  buf[0] = 0;
  return A & 0xFFFF;
 }

 uint32 a = A & 0xFFFF;
 Otto::GameInfo->Debugger->Disassemble(a, 0xFFFFFFFF, buf);
 return a;
}

// Breakpoints. Types are mednafen's BPOINT_* (debug.h):
// 1=read 2=write 3=PC 4=io-read 5=io-write 6=aux-read(vram/pram) 7=aux-write.
//
// The PC is captured exactly, at the instruction that tripped, but the
// machine is NOT frozen there: the callback records and returns, the frame
// runs to completion, and the frontend pauses at the frame boundary. So
// otto_dbg_bp_pc() is precise while the register/memory views show the
// machine at end-of-frame. Only the first trip per frame is reported.
static void DbgCPUCB(uint32 PC, bool bpoint)
{
 if(bpoint && !dbg_bp_hit)
 {
  dbg_bp_hit = true;
  dbg_bp_pc = PC;
 }
}

EMSCRIPTEN_KEEPALIVE void otto_dbg_bp_add(int type, uint32 a1, uint32 a2)
{
 if(!DbgReady())
  return;

 // The core walks the range one address at a time with its bound test INSIDE
 // the loop, so an unclamped a2 is a multi-billion iteration hang with the
 // page's only thread held. Addresses are 16-bit; clamp before handing over.
 a1 &= 0xFFFF;
 a2 &= 0xFFFF;
 if(a2 < a1)
  a2 = a1;

 Otto::GameInfo->Debugger->AddBreakPoint(type, a1, a2, true);
 Otto::GameInfo->Debugger->SetCPUCallback(DbgCPUCB, false);
}

EMSCRIPTEN_KEEPALIVE void otto_dbg_bp_flush(int type)
{
 if(!DbgReady())
  return;

 Otto::GameInfo->Debugger->FlushBreakPoints(type);
}

// Drop the CPU callback entirely (call after clearing the last breakpoint, or
// after a step, so the core removes its per-instruction hook and runs at full
// speed again — leaving it installed costs ~65%, and once a breakpoint has
// fired the core latches it into continuous mode, which costs ~80%).
EMSCRIPTEN_KEEPALIVE void otto_dbg_watch_off(void)
{
 if(!DbgReady())
  return;

 Otto::GameInfo->Debugger->SetCPUCallback(NULL, false);
}

EMSCRIPTEN_KEEPALIVE int otto_dbg_bp_hit(void)   // read-and-clear
{
 const int r = dbg_bp_hit;
 dbg_bp_hit = false;
 return r;
}

EMSCRIPTEN_KEEPALIVE uint32 otto_dbg_bp_pc(void) { return dbg_bp_pc; }

// ---- instruction stepping --------------------------------------------------
// The pce frame loop is just HuCPU.Run() driven by the VCE's event handler
// (installed by every normal frame), and HuC6280::Run(StepMode=true) executes
// exactly one instruction while still servicing events. So after at least one
// frame has run, stepping is: sync-exactly via the continuous CPU callback,
// run one instruction, drop back to breakpoint-only mode. Resuming normal
// frames afterward is safe: mednafen pce frames are variable-length, so the
// next Emulate() simply completes the current video frame from wherever the
// machine stands.

EMSCRIPTEN_KEEPALIVE void otto_dbg_step(void)
{
 if(!DbgSteppable())
  return;

 // continuous mode makes the core's CPUHandler sync the VCE to the exact
 // cycle before the instruction executes (it also feeds DbgCPUCB, harmless)
 Otto::GameInfo->Debugger->SetCPUCallback(DbgCPUCB, true);
 MDFN_IEN_PCE::HuCPU.Run(true);
 // Back to breakpoint-only mode. This must stay DbgCPUCB, not NULL: the core
 // keeps its per-instruction hook installed for as long as any breakpoint
 // exists, and only REPORTS through a non-null callback — so handing back a
 // null one costs full stepping speed and silently stops every breakpoint.
 // Call otto_dbg_watch_off() to genuinely detach.
 Otto::GameInfo->Debugger->SetCPUCallback(DbgCPUCB, false);
 dbg_bp_hit = false;            // a step onto a breakpoint is not a trap
}

// framebuffer access. Guarded like the debugger exports: the page can call
// these before any cart is chosen, and Surface does not exist until one is.
EMSCRIPTEN_KEEPALIVE uint8_t* otto_fb_ptr(void) { return Otto::Surface ? (uint8_t*)Otto::Surface->pixels : nullptr; }
EMSCRIPTEN_KEEPALIVE int otto_fb_pitch(void) { return Otto::Surface ? (int)Otto::Surface->pitchinpix * 4 : 0; }
EMSCRIPTEN_KEEPALIVE int otto_display_x(void) { return Otto::Espec.DisplayRect.x; }
EMSCRIPTEN_KEEPALIVE int otto_display_y(void) { return Otto::Espec.DisplayRect.y; }
EMSCRIPTEN_KEEPALIVE int otto_display_w(void) { return Otto::Espec.DisplayRect.w; }
EMSCRIPTEN_KEEPALIVE int otto_display_h(void) { return Otto::Espec.DisplayRect.h; }
EMSCRIPTEN_KEEPALIVE int32_t* otto_linewidths_ptr(void) { return Otto::LineWidths.data(); }

// The determinism oracle (test.sh oracle). Exported rather than recomputed on
// the JS side so the wasm and native builds are provably running the SAME
// hash over the same pixels — a reimplementation could drift and hide exactly
// the miscompile this exists to catch.
EMSCRIPTEN_KEEPALIVE uint32_t otto_visible_hash(void)
{
 if(!Otto::Loaded || !Otto::Surface)
  return 0;
 return VisibleHash();
}

// audio access
EMSCRIPTEN_KEEPALIVE int16_t* otto_sound_ptr(void) { return Otto::SoundBuf.data(); }
EMSCRIPTEN_KEEPALIVE int otto_sound_frames(void) { return Otto::Espec.SoundBufSize; }

// save states: otto_state_save() returns the snapshot size (0 = failure) and
// keeps the data readable at otto_state_ptr() until the next call.
static std::vector<uint8> StateBuf;

EMSCRIPTEN_KEEPALIVE int otto_state_save(void)
{
 if(!Otto::SaveState(StateBuf))
  return 0;
 return (int)StateBuf.size();
}

EMSCRIPTEN_KEEPALIVE uint8_t* otto_state_ptr(void) { return StateBuf.data(); }

EMSCRIPTEN_KEEPALIVE int otto_state_load(const uint8_t* data, int size)
{
 return Otto::LoadState(data, (size_t)size) ? 1 : 0;
}

}	// extern "C"

#endif	// __EMSCRIPTEN__
