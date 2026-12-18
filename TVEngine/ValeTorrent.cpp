// One short-lived libtorrent session per movie. Only the Swift actor calls this API.
#include "ValeTorrent.h"
#include <libtorrent/session.hpp>
#include <libtorrent/magnet_uri.hpp>
#include <libtorrent/torrent_info.hpp>
#include <libtorrent/torrent_status.hpp>
#include <libtorrent/alert_types.hpp>
#include <libtorrent/alert.hpp>
#include <libtorrent/ip_filter.hpp>
#include <algorithm>
#include <cstring>
#include <deque>
#include <memory>
#include <set>
#include <string>
#include <vector>

namespace lt = libtorrent;

static lt::settings_pack playbackSettings() {
    using S = lt::settings_pack;
    S p;
    p.set_str(S::user_agent, "ValeTV/1.2");
    p.set_bool(S::enable_lsd, false);
    p.set_bool(S::enable_upnp, false);
    p.set_bool(S::enable_natpmp, false);
    p.set_bool(S::ssrf_mitigation, true);
    p.set_int(S::connections_limit, 60);
    p.set_int(S::max_peerlist_size, 1500);
    p.set_int(S::alert_queue_size, 512);
    p.set_int(S::max_metadata_size, 8000000);
    p.set_int(S::aio_threads, 2);
    p.set_str(S::listen_interfaces, "0.0.0.0:0,[::]:0");
#ifdef VALE_LOOPBACK_TEST
    p.set_str(S::listen_interfaces, "127.0.0.1:0");
    p.set_bool(S::enable_dht, false);
    p.set_bool(S::enable_incoming_utp, false);
    p.set_bool(S::enable_outgoing_utp, false);
    p.set_str(S::dht_bootstrap_nodes, "");
#endif
    return p;
}

struct VTStream {
    lt::session session{playbackSettings()};
    lt::torrent_handle handle;
    int index = -1;
    int pieceLength = 0;
    int64_t start = 0, length = 0;
    std::string extension;
    struct Piece {
        int number;
        boost::shared_array<char> bytes;
        int length;
    };
    std::deque<Piece> ready;
    std::set<int> pending;
    int64_t retained = 0;
    bool failed = false;

    void drain() {
        std::vector<lt::alert*> alerts;
        session.pop_alerts(&alerts);
        for (auto *alert : alerts) {
            if (auto *read = lt::alert_cast<lt::read_piece_alert>(alert)) {
                int piece = int(read->piece);
                pending.erase(piece);
                if (read->error || !read->buffer || read->size <= 0) continue;
                while (!ready.empty() && retained + read->size > 48 * 1024 * 1024) {
                    retained -= ready.front().length;
                    ready.pop_front();
                }
                retained += read->size;
                ready.push_back({piece, read->buffer, read->size});
            }
            if (lt::alert_cast<lt::file_error_alert>(alert) || lt::alert_cast<lt::torrent_error_alert>(alert))
                failed = true;
        }
    }

    int64_t prepare() {
        drain();
        if (failed || handle.status().errc) return -1;
        if (length) return length;
        auto ti = handle.torrent_file();
        if (!ti) return 0;
        auto const& files = ti->files();
        if (files.num_files() > 50000 || files.piece_length() <= 0 ||
            files.piece_length() > 32 * 1024 * 1024) return -2;
        static const std::set<std::string> movies = {
            "mp4", "mkv", "avi", "mov", "m4v", "webm", "mpg", "mpeg", "ts", "m2ts", "wmv"
        };
        for (auto i : files.file_range()) {
            if (index >= 0 && int(i) != index) continue;
            if (files.pad_file_at(i) || (files.file_flags(i) & lt::file_storage::flag_symlink)) continue;
            std::string name(files.file_name(i));
            auto dot = name.find_last_of('.');
            if (dot == std::string::npos) continue;
            auto ext = name.substr(dot + 1);
            for (char& ch : ext) if (ch >= 'A' && ch <= 'Z') ch += 'a' - 'A';
            if (!movies.count(ext) || files.file_size(i) <= length) continue;
            length = files.file_size(i);
            start = files.file_offset(i);
            extension = ext;
        }
        if (length <= 0) return -2;
        pieceLength = files.piece_length();
        return length;
    }

    // Never hand the player unverified disk data. libtorrent emits read_piece_alert after hashing.
    int read(int64_t offset, void *out, int capacity) {
        if (!out || offset < 0 || offset >= length || capacity <= 0 || pieceLength <= 0) return -1;
        drain();
        if (failed) return -1;
        int current = int((start + offset) / pieceLength);
        int within = int((start + offset) % pieceLength);
        int last = int((start + length - 1) / pieceLength);
        int ahead = std::min(12, 8 * 1024 * 1024 / pieceLength);
        for (int i = current; i <= std::min(last, current + ahead); ++i) {
            auto hit = std::find_if(ready.begin(), ready.end(), [i](const Piece& p){return p.number == i;});
            if (hit != ready.end()) {
                if (i != current) continue;
                if (within >= hit->length) return -1;
                int n = int(std::min<int64_t>(length - offset, std::min(capacity, hit->length - within)));
                std::memcpy(out, hit->bytes.get() + within, size_t(n));
                return n;
            }
            if (pending.count(i)) continue;
            if (pending.size() >= 32) {
                if (i != current) break;
                auto stale = *pending.begin();
                pending.erase(stale);
                handle.reset_piece_deadline(lt::piece_index_t(stale));
            }
            pending.insert(i);
            handle.set_piece_deadline(lt::piece_index_t(i), (i-current)*200,
                                      lt::torrent_handle::alert_when_available);
        }
        return 0;
    }
};

VTStream *vt_open(const char *magnet, const char *directory, int32_t index) try {
    if (!magnet || !directory || !*directory || index < -1 || std::strlen(magnet) > 65536) return nullptr;
    lt::error_code ec;
    auto args = lt::parse_magnet_uri(magnet, ec);
    if (ec || !args.info_hashes.has_v1()) return nullptr;
    args.save_path = directory;
    args.flags &= ~(lt::torrent_flags::paused | lt::torrent_flags::auto_managed);
    args.flags |= lt::torrent_flags::default_dont_download | lt::torrent_flags::override_web_seeds;
    args.url_seeds.clear();
    args.http_seeds.clear();
    args.file_priorities.clear();
    args.peers.clear();
    args.dht_nodes.clear();
    args.storage_mode = lt::storage_mode_sparse;
    auto stream = std::make_unique<VTStream>();
    stream->index = index;
#ifndef VALE_LOOPBACK_TEST
    lt::ip_filter filter;
    const auto deny = [&filter](const char *a, const char *b) {
        filter.add_rule(lt::make_address(a), lt::make_address(b), lt::ip_filter::blocked);
    };
    deny("0.0.0.0","0.255.255.255");
    deny("10.0.0.0","10.255.255.255");
    deny("100.64.0.0","100.127.255.255");
    deny("127.0.0.0","127.255.255.255");
    deny("169.254.0.0","169.254.255.255");
    deny("172.16.0.0","172.31.255.255");
    deny("192.168.0.0","192.168.255.255");
    deny("224.0.0.0","255.255.255.255");
    deny("::","::1");
    deny("fc00::","fdff:ffff:ffff:ffff:ffff:ffff:ffff:ffff");
    deny("fe80::","ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff");
    stream->session.set_ip_filter(filter);
#endif
    stream->handle = stream->session.add_torrent(args, ec);
    if (ec || !stream->handle.is_valid()) return nullptr;
    return stream.release();
} catch (...) { return nullptr; }

int64_t vt_prepare(VTStream *s) try { return s ? s->prepare() : -1; } catch (...) { return -1; }
const char *vt_extension(VTStream *s) { return s ? s->extension.c_str() : ""; }
int32_t vt_peers(VTStream *s) try { return s ? s->handle.status().num_peers : 0; } catch (...) { return 0; }
int32_t vt_read(VTStream *s, int64_t offset, void *bytes, int32_t capacity) try {
    return s ? s->read(offset, bytes, capacity) : -1;
} catch (...) { return -1; }
void vt_close(VTStream *s) { delete s; }
