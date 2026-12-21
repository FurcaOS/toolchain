// Writes a seed corpus for load_fuzz into the directory given: the hello
// image of base §12, the hello program of addendum A §12, and the protocol
// library and its user.
#include <filesystem>
#include <iostream>

#include "support/hello_so.hpp"
#include "support/protocol_lib.hpp"

int main(int argc, char** argv) {
    if (argc != 2) {
        std::cerr << "usage: make_seeds <directory>\n";
        return 64;
    }
    const std::filesystem::path dir{argv[1]};
    std::filesystem::create_directories(dir);
    using ufork::elf::write_image;
    using ufork::elf::write_shared_object;
    test::put(dir / "hello.elf", write_image(test::hello_image()));
    test::put(dir / "hello-nodebug.elf", write_image(test::hello_image(false, false)));
    test::put(dir / "hello.so", write_shared_object(test::hello_so()));
    test::put(dir / "examples.cell.so", write_shared_object(test::protocol_library()));
    test::put(dir / "user.so", write_shared_object(test::protocol_user()));
    return 0;
}
