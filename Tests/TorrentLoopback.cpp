// An isolated swarm with an in-memory torrent description, one seed and Vale's actual reader.
#define VALE_LOOPBACK_TEST
#ifdef VALE_RELAY_TEST
#define vt_open openForTest
#endif
#include "../TVEngine/ValeTorrent.cpp"
#ifdef VALE_RELAY_TEST
#undef vt_open
#endif
#include <libtorrent/create_torrent.hpp>
#include <libtorrent/bencode.hpp>
#include <libtorrent/hex.hpp>
#include <libtorrent/hasher.hpp>
#include <filesystem>
#include <fstream>
#include <thread>
#include <iostream>
namespace fs = std::filesystem;
using namespace std::chrono_literals;
void require(bool ok, const char *message) {
    if (!ok) throw std::runtime_error(message);
    std::cout << "PASS " << message << std::endl;
}

#ifdef VALE_RELAY_TEST
// The fixture is generated from the bundled movie. No outside trackers or peers.
extern "C" VTStream* vt_open(const char*,const char* cache,int32_t index) try {
    fs::path dir(cache);
    std::ifstream file(std::getenv("VALE_TEST_MOVIE"),std::ios::binary);
#else
int main(int argc,char **argv) try {
    if (argc != 3) return 1;
    fs::path dir(argv[1]);
    fs::create_directories(dir/"download");
    std::ifstream file(argv[2],std::ios::binary);
#endif
    fs::create_directories(dir/"seed"/"show");
    std::string prefix(713,'X');
    std::string clip{std::istreambuf_iterator<char>(file),{}};
    require(clip.size()>32768, "test video loaded");
    std::string content = prefix+clip;
    std::ofstream(dir/"seed/show/extra.txt") << prefix;
    std::ofstream(dir/"seed/show/clip.mov",std::ios::binary) << clip;
    lt::file_storage storage;
    storage.add_file("show/extra.txt",prefix.size());
    storage.add_file("show/clip.mov",clip.size());
    lt::create_torrent desc(storage,32768,lt::create_torrent::v1_only);
    for (int n=0; n<desc.num_pieces(); ++n)
        desc.set_hash(lt::piece_index_t(n),lt::hasher(content.data()+n*32768,int(std::min<size_t>(32768,content.size()-n*32768))).final());
    std::vector<char> data;
    lt::bencode(std::back_inserter(data),desc.generate());
    lt::add_torrent_params params;
    params.ti = std::make_shared<lt::torrent_info>(data.data(),int(data.size()));
    params.save_path = (dir/"seed").string();
    params.flags |= lt::torrent_flags::seed_mode;
    params.flags &= ~(lt::torrent_flags::paused|lt::torrent_flags::auto_managed);
    static lt::session seeder{playbackSettings()};
    auto source = seeder.add_torrent(params);
    auto magnet = lt::make_magnet_uri(*params.ti);
#ifdef VALE_RELAY_TEST
    auto* stream = openForTest(magnet.c_str(),cache,index);
    if (stream) stream->handle.connect_peer({lt::make_address("127.0.0.1"),seeder.listen_port()});
    return stream;
} catch (...) { return nullptr; }
#else
    std::unique_ptr<VTStream,decltype(&vt_close)> reader(vt_open(magnet.c_str(),(dir/"download").c_str(),1),vt_close);
    VTStream* s = reader.get();
    require(s && seeder.listen_port()>0,"local seed and magnet reader started");
    auto join = [&] { s->handle.connect_peer({lt::make_address("127.0.0.1"), seeder.listen_port()}); };
    join();
    int64_t size = 0;
    for(int n=0;n<260 && (size=vt_prepare(s))==0;++n) {
        std::this_thread::sleep_for(50ms);
        if(n%60==59) join();
    }
    require(size==int64_t(clip.size()) && std::string(vt_extension(s))=="mov","metadata and indexed file selected over loopback");
    auto verify = [&](size_t pos,size_t remaining) {
        std::vector<char> chunk(65000);
        int attempts=0;
        while (remaining) {
            int length=vt_read(s,pos,chunk.data(),int(std::min(remaining,chunk.size())));
            if (length<0 || ++attempts > 350) return false;
            if (!length) { std::this_thread::sleep_for(40ms); continue; }
            if (memcmp(clip.data()+pos,chunk.data(),size_t(length))) return false;
            pos+=length;
            remaining-=length;
            attempts=0;
        }
        return true;
    };
    require(verify(clip.size()-4123,4123),"seek to final bytes without downloading the beginning");
    require(verify(0,clip.size()),"all decoded torrent bytes match the original clip, including the shared piece");
    char ch;
    require(vt_read(s,clip.size(),&ch,1)<0,"reject past end of file");
    reader.reset();
    return 0;
} catch (std::exception const &ex) { std::cerr << ex.what() << std::endl;return 1; }
#endif
