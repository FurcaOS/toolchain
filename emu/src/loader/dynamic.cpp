// Operating-system mode (emulator design §6, addendum A §10.1).
#include <algorithm>
#include <array>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <iterator>
#include <system_error>

#include "ufork/elf/byte_reader.hpp"
#include "ufork/elf/dynamic.hpp"
#include "ufork/elf/relr.hpp"
#include "ufork/loader/loader.hpp"

namespace ufork {

// A shared object after the checks of step 1.
struct SharedFile {
    elf::Header header;
    elf::ProgramHeader rom;  // the PT_LOAD segment with PF_X
    elf::Dynamic dyn;
    elf::Notes notes;
    Raw quads = 0;
};

namespace {

std::unexpected<LoadError> fail(LoadErrorKind kind, std::string message,
                                std::optional<std::uint64_t> offset = std::nullopt) {
    return std::unexpected(LoadError{kind, std::move(message), offset});
}

// How to give `map[key]` back the state it has now.
template <typename Map>
std::function<void()> restore(Map& map, const typename Map::key_type& key) {
    const auto it = map.find(key);
    if (it == map.end()) return [&map, key] { map.erase(key); };
    return [&map, key, old = it->second] { map.insert_or_assign(key, old); };
}

std::string hex(std::uint64_t v) {
    std::array<char, 24> buf{};
    std::snprintf(buf.data(), buf.size(), "0x%llx", static_cast<unsigned long long>(v));
    return buf.data();
}

// Step 1: the header, the program headers of addendum §4.1, the dynamic
// section and its tables, and the notes.
std::expected<SharedFile, LoadError> check_shared(const Machine& m,
                                                  std::span<const std::byte> bytes,
                                                  const std::string& name, bool program) {
    const elf::ByteReader file{bytes};
    const auto header = elf::read_header(file);
    if (!header) return std::unexpected(header.error());
    if (header->type != elf::ET_DYN) {
        return fail(LoadErrorKind::header, name + ": a shared object must be ET_DYN; e_type is " +
                                               std::to_string(header->type));
    }
    const auto phdrs = elf::read_program_headers(file, *header);
    if (!phdrs) return std::unexpected(phdrs.error());
    const elf::ProgramHeader* rom = nullptr;
    const elf::ProgramHeader* tables = nullptr;
    const elf::ProgramHeader* dynamic = nullptr;
    const elf::ProgramHeader* note = nullptr;
    for (std::size_t i = 0; i < phdrs->size(); ++i) {
        const auto& ph = (*phdrs)[i];
        const std::uint64_t at = header->phoff + i * elf::PHDR_SIZE;
        const elf::ProgramHeader** slot = nullptr;
        std::string what;
        if (ph.type == elf::PT_LOAD && (ph.flags & elf::PF_X) != 0) {
            slot = &rom;
            what = "PT_LOAD segment with PF_X";
        } else if (ph.type == elf::PT_LOAD) {
            slot = &tables;
            what = "PT_LOAD segment without PF_X";
        } else if (ph.type == elf::PT_DYNAMIC) {
            slot = &dynamic;
            what = "PT_DYNAMIC segment";
        } else if (ph.type == elf::PT_NOTE) {
            slot = &note;
            what = "PT_NOTE segment";
        } else if (ph.type == elf::PT_NULL) {
            continue;
        } else {
            return fail(LoadErrorKind::segment,
                        name + ": segment " + std::to_string(i) + " has the type " + hex(ph.type) +
                            ", which a shared object does not have",
                        at);
        }
        if (*slot != nullptr) {
            return fail(LoadErrorKind::segment,
                        name + ": segment " + std::to_string(i) + " is a second " + what, at);
        }
        *slot = &ph;
    }
    if (rom == nullptr || tables == nullptr || dynamic == nullptr || note == nullptr) {
        return fail(LoadErrorKind::segment,
                    name +
                        ": a shared object needs two PT_LOAD segments, one with PF_X, a "
                        "PT_DYNAMIC and a PT_NOTE segment");
    }
    if (rom->vaddr != 0 || rom->filesz != rom->memsz || rom->filesz % elf::QUAD_SIZE != 0) {
        return fail(LoadErrorKind::segment,
                    name + ": the ROM segment must be at address 0 and of whole quads, in the file",
                    rom->offset);
    }
    if (const auto r = file.range(rom->offset, rom->filesz, "the ROM segment"); !r) {
        return std::unexpected(r.error());
    }
    SharedFile out{.header = *header,
                   .rom = *rom,
                   .dyn = {},
                   .notes = {},
                   .quads = rom->filesz / elf::QUAD_SIZE};
    auto dyn = elf::read_dynamic(file, *phdrs);
    if (!dyn) return std::unexpected(dyn.error());
    if (auto t = elf::read_dynamic_tables(file, *dyn); !t) return std::unexpected(t.error());
    out.dyn = std::move(*dyn);
    if (program && !out.dyn.is_program()) {
        return fail(LoadErrorKind::header,
                    name + " is a library, not a program: DT_FLAGS_1 lacks DF_1_PIE");
    }
    if (!program && out.dyn.is_program()) {
        return fail(LoadErrorKind::header,
                    name + " is a program, not a library: DT_FLAGS_1 has DF_1_PIE");
    }
    if (program && (header->entry % elf::QUAD_SIZE != 0 || header->entry >= rom->filesz)) {
        return fail(LoadErrorKind::header, name + ": e_entry " + hex(header->entry) +
                                               " is not a quad inside the ROM segment of " +
                                               hex(rom->filesz) + " bytes");
    }
    auto notes = elf::read_notes(file, *note);
    if (!notes) return std::unexpected(notes.error());
    out.notes = std::move(*notes);
    if (!out.notes.target) {
        return fail(LoadErrorKind::note, name + ": the target note NT_FURCA_TARGET is missing");
    }
    if (out.notes.target->machine != elf::MACHINE_OS) {
        return fail(LoadErrorKind::target, name + ": the target note names machine " +
                                               std::to_string(out.notes.target->machine) +
                                               ", not 3 (Os)");
    }
    if (program) {
        for (const std::int32_t key : out.notes.devices.value_or(std::vector<std::int32_t>{})) {
            if (!m.has_device(key)) {
                return fail(LoadErrorKind::target, name + " needs device " + std::to_string(key) +
                                                       ", which is not installed");
            }
        }
    }
    return out;
}

std::expected<std::vector<std::byte>, LoadError> read_whole(const std::filesystem::path& path) {
    std::ifstream in(path, std::ios::binary);
    std::vector<char> chars((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
    if (!in.good() && !in.eof()) {
        return fail(LoadErrorKind::library, "cannot read " + path.string());
    }
    std::vector<std::byte> bytes(chars.size());
    std::memcpy(bytes.data(), chars.data(), chars.size());
    return bytes;
}

// The quads of the ROM segment, as they are in the file.
std::vector<Quad> rom_quads(std::span<const std::byte> bytes, const SharedFile& f) {
    std::vector<Quad> quads(f.quads);
    for (Raw q = 0; q < f.quads; ++q) {
        for (std::size_t i = 0; i < 4; ++i) {
            const std::uint64_t at = f.rom.offset + q * elf::QUAD_SIZE + i * elf::WORD_SIZE;
            quads[q][i] =
                Word::from_raw(elf::ByteReader::load_le<std::uint64_t>(bytes.subspan(at, 8)));
        }
    }
    return quads;
}

}  // namespace

std::expected<std::size_t, LoadError> Loader::load_shared(std::span<const std::byte> bytes,
                                                          const std::string& name, bool program,
                                                          std::vector<std::string>& chain) {
    // 1. Check.
    auto f = check_shared(m_, bytes, name, program);
    if (!f) return std::unexpected(f.error());
    // 2. Reuse a file whose build id is loaded.
    if (f->notes.build_id) {
        for (std::size_t i = 0; i < map_.size(); ++i) {
            if (map_[i].build_id == f->notes.build_id) return i;
        }
    }
    // 3. Load the libraries, depth first.
    const std::string self = program ? name : f->dyn.soname.value_or(name);
    chain.push_back(self);
    std::vector<std::size_t> libs;
    for (const std::string& needed : f->dyn.needed) {
        if (const auto at = std::find(chain.begin(), chain.end(), needed); at != chain.end()) {
            std::string path;
            for (auto it = at; it != chain.end(); ++it)
                path += *it + " -> ";
            return fail(LoadErrorKind::library, "library cycle: " + path + needed);
        }
        const auto path = find_library(needed);
        if (!path) return std::unexpected(path.error());
        const auto lib_bytes = read_whole(*path);
        if (!lib_bytes) return std::unexpected(lib_bytes.error());
        const auto lib = load_shared(*lib_bytes, needed, false, chain);
        if (!lib) return std::unexpected(lib.error());
        libs.push_back(*lib);
    }
    chain.pop_back();
    // 4. Check modules: each in the machine once, and the imported ones as
    // the libraries export them.
    for (const auto& mod : f->dyn.module_entries) {
        if (const auto it = modules_.find(mod.name); it != modules_.end()) {
            return fail(LoadErrorKind::module,
                        "module " + mod.name + " is defined by " + it->second + " and by " + self);
        }
    }
    for (const auto& need : f->dyn.needed_entries) {
        if (need.library >= libs.size()) {
            return fail(LoadErrorKind::module,
                        self + ": module " + need.name + " is needed from library " +
                            std::to_string(need.library) + " of " + std::to_string(libs.size()));
        }
        const LoadedFile& lib = map_[libs[need.library]];
        const auto it =
            std::find_if(lib.modules.begin(), lib.modules.end(),
                         [&](const elf::ModuleEntry& e) { return e.name == need.name; });
        if (it == lib.modules.end() || !it->exported) {
            return fail(LoadErrorKind::module, self + " needs module " + need.name + ", which " +
                                                   lib.name + " does not export");
        }
        if (it->interface != need.interface) {
            return fail(LoadErrorKind::module,
                        self + " was compiled against another interface of module " + need.name +
                            " than " + lib.name + " has");
        }
    }
    // 5. Allocate; the quads are copied after relocation.
    const auto base = allocate_rom(f->quads, std::nullopt);
    if (!base) {
        LoadError e = base.error();
        e.message = self + ": " + e.message;
        return std::unexpected(e);
    }
    std::vector<Quad> quads = rom_quads(bytes, *f);
    // 6. Place the tag blocks the file owns.
    std::map<std::string, Num> tags;
    for (const auto& sym : f->dyn.symbols) {
        if (sym.type != elf::STT_UFORK_TAGS || sym.shndx == elf::SHN_UNDEF) continue;
        const auto at = place_tags(sym, self);
        if (!at) return std::unexpected(at.error());
        tags[sym.name] = *at;
    }
    // 7. Make the atoms the machine lacks.
    for (const auto& sym : f->dyn.symbols) {
        if (sym.type != elf::STT_UFORK_ATOM) continue;
        const auto a = sym.name == "#:symbol_t" ? make_symbol_t() : make_atom(sym.name);
        if (!a) return std::unexpected(a.error());
    }
    // 8. Relocate, 9. validate, and copy.
    if (auto r = relocate(*f, *base, tags, quads, self); !r) return std::unexpected(r.error());
    if (auto r = validate(*f, *base, quads, self); !r) return std::unexpected(r.error());
    if (m_.rom_write(*base, quads) != E_OK) {
        return fail(LoadErrorKind::rom, self + ": ROM is full");
    }
    // 10. Record the file in the load map.
    LoadedFile entry{.name = self,
                     .build_id = f->notes.build_id,
                     .base = *base,
                     .quads = f->quads,
                     .symbols = {},
                     .is_static = false,
                     .is_program = program,
                     .dynsyms = f->dyn.symbols,
                     .tags = tags,
                     .needed = {},
                     .modules = f->dyn.module_entries,
                     .entry = program ? Word::rom(*base + f->header.entry / elf::QUAD_SIZE) : UNDEF,
                     .devices = program ? f->notes.devices : std::nullopt};
    for (const std::size_t lib : libs)
        entry.needed.push_back(map_[lib].name);
    // Reports name sites by .symtab, or else by the defined .dynsym entries.
    if (auto syms = elf::read_static_symbols(elf::ByteReader{bytes}, f->header);
        syms && !syms->empty()) {
        entry.symbols = std::move(*syms);
    } else {
        entry.symbols = elf::SymbolMap{f->dyn.symbols};
    }
    for (const auto& mod : entry.modules) {
        undo_.push_back(restore(modules_, mod.name));
        modules_.emplace(mod.name, self);
    }
    if (!program) {  // a program exports nothing (addendum §6.1)
        for (const auto& sym : f->dyn.symbols) {
            if (sym.bind == elf::STB_LOCAL || sym.shndx == elf::SHN_UNDEF) continue;
            if (sym.type == elf::STT_FUNC || sym.type == elf::STT_OBJECT) {
                undo_.push_back(restore(symbols_, sym.name));
                symbols_[sym.name] = sym.shndx == elf::SHN_ABS
                                         ? Word::from_raw(sym.value)
                                         : Word::rom(*base + sym.value / elf::QUAD_SIZE);
            }
        }
        for (const auto& sym : f->dyn.symbols) {
            if (sym.type == elf::STT_UFORK_TAGS && sym.bind != elf::STB_LOCAL &&
                tags.contains(sym.name)) {
                undo_.push_back(restore(tag_symbols_, sym.name));
                tag_symbols_[sym.name] = tags[sym.name];
            }
        }
    }
    map_.push_back(std::move(entry));
    undo_.push_back([this] { map_.pop_back(); });
    return map_.size() - 1;
}

std::expected<void, LoadError> Loader::load_program(std::span<const std::byte> file,
                                                    const std::string& name) {
    if (std::any_of(map_.begin(), map_.end(), [](const LoadedFile& f) { return f.is_static; })) {
        return fail(LoadErrorKind::rom, "the machine holds a static image");
    }
    std::vector<std::string> chain;
    undo_.clear();
    auto program = load_shared(file, name, true, chain);
    // 10. Start: the bootstrap actor of this instance, with its devices.
    std::expected<void, LoadError> started;
    if (program) {
        const LoadedFile& p = map_[*program];
        started = boot(p.entry, grants_for(p.devices));
    }
    if (!program || !started) {
        for (auto it = undo_.rbegin(); it != undo_.rend(); ++it)
            (*it)();
        undo_.clear();
        sync_ranges();
        return std::unexpected(program ? started.error() : program.error());
    }
    undo_.clear();
    sync_ranges();
    return {};
}

std::expected<std::filesystem::path, LoadError> Loader::find_library(
    const std::string& name) const {
    std::string searched;
    for (const auto& dir : options_.lib_path) {
        auto path = dir / (name + ".so");
        std::error_code ec;
        if (std::filesystem::is_regular_file(path, ec)) return path;
        searched += (searched.empty() ? "" : ", ") + dir.string();
    }
    return fail(LoadErrorKind::library,
                "library " + name + " not found as " + name + ".so in " +
                    (searched.empty() ? std::string("no library directory") : searched));
}

namespace {

constexpr std::array<char, 4> FIELDS{'T', 'X', 'Y', 'Z'};

std::string type_name(std::uint32_t t) {
    switch (t) {
        case elf::R_UFORK_NONE:
            return "R_UFORK_NONE";
        case elf::R_UFORK_VALUE32:
            return "R_UFORK_VALUE32";
        case elf::R_UFORK_TAG32:
            return "R_UFORK_TAG32";
        case elf::R_UFORK_VALUE64:
            return "R_UFORK_VALUE64";
        case elf::R_UFORK_TAG64:
            return "R_UFORK_TAG64";
        case elf::R_UFORK_ABS64:
            return "R_UFORK_ABS64";
        case elf::R_UFORK_RELATIVE32:
            return "R_UFORK_RELATIVE32";
        case elf::R_UFORK_RELATIVE64:
            return "R_UFORK_RELATIVE64";
        default:
            return "type " + std::to_string(t);
    }
}

}  // namespace

std::expected<void, LoadError> Loader::relocate(const SharedFile& f, Raw base,
                                                const std::map<std::string, Num>& tags,
                                                std::vector<Quad>& quads,
                                                const std::string& name) const {
    // The word at a byte offset of the ROM segment.
    const auto word_at = [&](std::uint64_t offset,
                             const std::string& what) -> std::expected<Word*, LoadError> {
        if (offset % elf::WORD_SIZE != 0 || offset >= f.quads * elf::QUAD_SIZE) {
            return fail(LoadErrorKind::relocation, name + ": " + what + " at " + hex(offset) +
                                                       " is not a word of the ROM segment");
        }
        return &quads[offset / elf::QUAD_SIZE][(offset % elf::QUAD_SIZE) / elf::WORD_SIZE];
    };
    const auto rom_plus = [](Word w, std::int64_t addend) -> std::optional<Word> {
        if (!w.is_rom() || addend % static_cast<std::int64_t>(elf::QUAD_SIZE) != 0)
            return std::nullopt;
        const std::int64_t q =
            static_cast<std::int64_t>(w.ofs()) + addend / static_cast<std::int64_t>(elf::QUAD_SIZE);
        if (q < 0) return std::nullopt;
        return Word::rom(static_cast<Raw>(q));
    };
    // .relr.dyn: add B to each word it names.
    const auto offsets = elf::decode_relr(f.dyn.relr_entries, f.dyn.relr.file_offset);
    if (!offsets) return std::unexpected(offsets.error());
    for (const std::uint64_t offset : *offsets) {
        const auto w = word_at(offset, "a .relr.dyn relocation");
        if (!w) return std::unexpected(w.error());
        if (!(*w)->is_rom()) {
            return fail(LoadErrorKind::relocation,
                        name + ": the word at " + hex(offset) +
                            " of a .relr.dyn relocation is not a ROM pointer");
        }
        **w = Word::rom(base + (*w)->ofs());
    }
    // .rela.dyn.
    for (std::size_t i = 0; i < f.dyn.relocations.size(); ++i) {
        const elf::Relocation& r = f.dyn.relocations[i];
        const std::uint64_t at = f.dyn.rela.file_offset + i * elf::RELA_SIZE;
        const std::string where = type_name(r.type) + " at " + hex(r.offset);
        const auto w = word_at(r.offset, type_name(r.type));
        if (!w) return std::unexpected(w.error());
        if (r.type == elf::R_UFORK_RELATIVE64) {
            const auto v = rom_plus(Word::rom(base), r.addend);
            if (!v)
                return fail(LoadErrorKind::relocation,
                            name + ": " + where + " has the addend " + std::to_string(r.addend) +
                                ", not a quad",
                            at);
            **w = *v;
            continue;
        }
        if (r.type != elf::R_UFORK_VALUE64 && r.type != elf::R_UFORK_TAG64) {
            return fail(LoadErrorKind::relocation,
                        name + ": " + where + " is not supported in a shared object", at);
        }
        if (r.symbol == 0 || r.symbol > f.dyn.symbols.size()) {
            return fail(LoadErrorKind::relocation, name + ": " + where + " has no symbol", at);
        }
        const elf::Symbol& sym = f.dyn.symbols[r.symbol - 1];
        const bool undefined = sym.shndx == elf::SHN_UNDEF;
        if (r.type == elf::R_UFORK_TAG64) {
            std::optional<Num> block;
            if (sym.type == elf::STT_UFORK_TAGS && !undefined) {
                if (const auto it = tags.find(sym.name); it != tags.end()) block = it->second;
            } else if (undefined && sym.type == elf::STT_NOTYPE) {
                if (const auto it = tag_symbols_.find(sym.name); it != tag_symbols_.end())
                    block = it->second;
                else if (!symbols_.contains(sym.name)) {
                    return fail(LoadErrorKind::symbol,
                                name + ": undefined symbol " + sym.name + " (" + where + ")", at);
                }
            }
            if (!block) {
                return fail(
                    LoadErrorKind::symbol,
                    name + ": " + where + " refers to " + sym.name + ", which is not a tag block",
                    at);
            }
            const Num tag = *block + r.addend;
            if (tag < FIX_MIN || tag > FIX_MAX) {
                return fail(LoadErrorKind::relocation,
                            name + ": the tag of " + where + " is not a fixnum", at);
            }
            **w = fix(tag);
            continue;
        }
        // R_UFORK_VALUE64.
        std::optional<Word> value;
        if (sym.type == elf::STT_UFORK_TAGS) {
            return fail(
                LoadErrorKind::symbol,
                name + ": " + where + " refers to the tag block " + sym.name + ", not a value", at);
        }
        if (sym.type == elf::STT_UFORK_ATOM) {
            const auto it = atoms_.find(sym.name);
            if (it == atoms_.end() || r.addend != 0) {
                return fail(
                    LoadErrorKind::symbol,
                    name + ": " + where + " refers to " + sym.name + ", which is not an atom", at);
            }
            value = it->second;
        } else if (undefined) {
            const auto it = symbols_.find(sym.name);
            if (it == symbols_.end()) {
                const std::string why =
                    tag_symbols_.contains(sym.name) ? ", a tag block, not a value" : "";
                return fail(LoadErrorKind::symbol,
                            name + ": undefined symbol " + sym.name + why + " (" + where + ")", at);
            }
            value = it->second.is_rom()
                        ? rom_plus(it->second, r.addend)
                        : (r.addend == 0 ? std::optional<Word>{it->second} : std::nullopt);
        } else if (sym.shndx == elf::SHN_ABS) {
            if (r.addend == 0) value = Word::from_raw(sym.value);
        } else {
            value = rom_plus(Word::rom(base), static_cast<std::int64_t>(sym.value) + r.addend);
        }
        if (!value) {
            return fail(LoadErrorKind::relocation,
                        name + ": " + where + " against " + sym.name + " has a bad addend", at);
        }
        **w = *value;
    }
    return {};
}

std::expected<void, LoadError> Loader::validate(const SharedFile& f, Raw base,
                                                const std::vector<Quad>& quads,
                                                const std::string& name) const {
    for (Raw q = 0; q < quads.size(); ++q) {
        for (std::size_t i = 0; i < 4; ++i) {
            const Word w = quads[q][i];
            if (w.is_fix()) continue;
            const std::uint64_t at = f.rom.offset + q * elf::QUAD_SIZE + i * elf::WORD_SIZE;
            const std::string field = name + ": quad " + std::to_string(q) + " (^" +
                                      hex(base + q).substr(2) + ") field " + FIELDS[i];
            if (!w.is_rom()) {
                return fail(LoadErrorKind::word,
                            field + (w.is_ram()   ? " is a RAM pointer"
                                     : w.is_cap() ? " is a capability"
                                                  : " is not a word a file may hold"),
                            at);
            }
            const Raw o = w.ofs();
            const bool loaded = o < ROM_BASE_OFS || (o < m_.config().rom_max && !rom_.is_free(o));
            if (!loaded) {
                return fail(LoadErrorKind::word,
                            field + " points to ^" + hex(o).substr(2) + ", which is not loaded ROM",
                            at);
            }
        }
    }
    return {};
}

std::expected<Raw, LoadError> Loader::allocate_rom(Raw n, std::optional<Raw> at) {
    if (at) {
        if (!rom_.take(*at, n)) {
            return fail(LoadErrorKind::rom,
                        "ROM at " + hex(*at) + " is not free for " + std::to_string(n) + " quads");
        }
    }
    const auto base =
        at ? std::expected<Raw, LoadError>{*at} : rom_.allocate(n, options_.base_from.value_or(0));
    if (base) {
        undo_.push_back([this, b = *base, n] {
            m_.rom_clear(b, n);
            rom_.release(b, n);
        });
    }
    return base;
}

std::expected<Word, LoadError> Loader::make_symbol_t(std::optional<Raw> where) {
    if (symbol_t_) return *symbol_t_;
    const auto at = allocate_rom(1, where);
    if (!at) return std::unexpected(at.error());
    const Quad q{TYPE_T, fix(1), UNDEF, UNDEF};
    if (m_.rom_write(*at, std::span<const Quad>{&q, 1}) != E_OK) {
        return fail(LoadErrorKind::rom, "ROM is full");
    }
    symbol_t_ = Word::rom(*at);
    undo_.push_back([this] { symbol_t_.reset(); });
    return *symbol_t_;
}

namespace {

// The code points of a UTF-8 name; nothing if it is not valid UTF-8.
std::optional<std::vector<Num>> code_points(std::string_view s) {
    std::vector<Num> out;
    for (std::size_t i = 0; i < s.size();) {
        const auto b0 = static_cast<unsigned char>(s[i]);
        const std::size_t len = b0 < 0x80           ? 1
                                : (b0 >> 5) == 0x6  ? 2
                                : (b0 >> 4) == 0xE  ? 3
                                : (b0 >> 3) == 0x1E ? 4
                                                    : 0;
        if (len == 0 || i + len > s.size()) return std::nullopt;
        Num cp = len == 1 ? b0 : b0 & (0x7F >> len);
        for (std::size_t k = 1; k < len; ++k) {
            const auto b = static_cast<unsigned char>(s[i + k]);
            if ((b & 0xC0) != 0x80) return std::nullopt;
            cp = (cp << 6) | (b & 0x3F);
        }
        out.push_back(cp);
        i += len;
    }
    return out;
}

}  // namespace

std::expected<Word, LoadError> Loader::make_atom(const std::string& name, std::optional<Raw> at) {
    if (const auto it = atoms_.find(name); it != atoms_.end()) return it->second;
    if (name.size() < 2 || name[0] != '#' || name[1] == ':') {
        return fail(LoadErrorKind::symbol, "the atom symbol " + name + " is not #name");
    }
    const auto cps = code_points(std::string_view{name}.substr(1));
    if (!cps) return fail(LoadErrorKind::symbol, "the atom symbol " + name + " is not UTF-8");
    const auto type = make_symbol_t();
    if (!type) return std::unexpected(type.error());
    const auto base = allocate_rom(1 + cps->size(), at);
    if (!base) return std::unexpected(base.error());
    // [symbol_t, name, #?, #?] and one [#pair_t, code point, next, #?] each.
    std::vector<Quad> quads;
    quads.push_back(Quad{*type, Word::rom(*base + 1), UNDEF, UNDEF});
    for (std::size_t i = 0; i < cps->size(); ++i) {
        const Word next = i + 1 < cps->size() ? Word::rom(*base + 2 + i) : NIL;
        quads.push_back(Quad{PAIR_T, fix((*cps)[i]), next, UNDEF});
    }
    if (m_.rom_write(*base, quads) != E_OK) return fail(LoadErrorKind::rom, "ROM is full");
    undo_.push_back(restore(atoms_, name));
    atoms_[name] = Word::rom(*base);
    return Word::rom(*base);
}

std::expected<Num, LoadError> Loader::place_tags(const elf::Symbol& sym, const std::string& file) {
    const auto size = static_cast<Num>(sym.size);
    const auto describe = [](const std::string& n, Num b, Num s) {
        return n + " [" + std::to_string(b) + ", " + std::to_string(b + s) + ")";
    };
    // A file loading again gets back the blocks it had (§10.2).
    if (const auto kept = kept_tags(sym)) return *kept;
    Num base = 0;
    const bool fixed = sym.shndx == elf::SHN_ABS;
    if (fixed) {
        base = static_cast<Num>(sym.value);
        if (base + size > PLACED_TAGS_BASE) {
            return fail(LoadErrorKind::tags, file + ": the fixed tag block " +
                                                 describe(sym.name, base, size) +
                                                 " reaches 2^29, where placed blocks begin");
        }
        for (const auto& [b, block] : tags_) {
            if (b < base + size && base < b + block.size) {
                return fail(LoadErrorKind::tags, file + ": the tag block " +
                                                     describe(sym.name, base, size) + " overlaps " +
                                                     describe(block.name, b, block.size) + " of " +
                                                     block.file);
            }
        }
    } else if (sym.shndx == elf::SHN_UFORK_TAGS) {
        base = PLACED_TAGS_BASE;
        for (auto it = tags_.lower_bound(PLACED_TAGS_BASE); it != tags_.end(); ++it) {
            if (it->first >= base + size) break;
            base = std::max(base, it->first + it->second.size);
        }
    } else {
        return fail(LoadErrorKind::tags,
                    file + ": the tag block " + sym.name + " is neither placed nor fixed");
    }
    if (size > 0) undo_.push_back(restore(tags_, base));
    tags_[base] = TagBlock{.size = size, .name = sym.name, .file = file, .fixed = fixed};
    return base;
}

std::optional<Word> Loader::exported(const std::string& name) const {
    const auto it = symbols_.find(name);
    if (it == symbols_.end()) return std::nullopt;
    return it->second;
}

std::optional<std::string> Loader::module_file(const std::string& module) const {
    const auto it = modules_.find(module);
    if (it == modules_.end()) return std::nullopt;
    return it->second;
}

std::optional<Word> Loader::atom(const std::string& name) const {
    const auto it = atoms_.find(name);
    if (it == atoms_.end()) return std::nullopt;
    return it->second;
}

}  // namespace ufork
