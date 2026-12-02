class Kingstack < Formula
  desc "Keep Claude Code, Codex, Cursor, Muse, OpenCode, and Antigravity on one set of rules"
  homepage "https://github.com/hassanGH-GG/kingstack"
  version "1.0.0"
  license "MIT"

  url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.0.0/kingstack-bundle-v1.0.0.tar.gz"
  sha256 "3829403e684cde4f790847d957d0558e511a7b9412fee437803f77ce1bb3cc29"

  on_macos do
    on_arm do
      resource "binary" do
        url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.0.0/kingstack-darwin-arm64"
        sha256 "283b29807bfe8ab59505c753391d25dc6bd63b6540ce3fedb26896b5cf36501d"
      end
    end
    on_intel do
      resource "binary" do
        url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.0.0/kingstack-darwin-x86_64"
        sha256 "379b424188963d217fa3311bb7241749a05b6c5be416b935238abb61ac9acb7b"
      end
    end
  end

  on_linux do
    on_arm do
      resource "binary" do
        url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.0.0/kingstack-linux-aarch64"
        sha256 "e4b62a8b9ab5aadb84cc2d47ca3ab8315ebc7e347d235fdd194807de13dd759e"
      end
    end
    on_intel do
      resource "binary" do
        url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.0.0/kingstack-linux-x86_64"
        sha256 "91d301fbce6fa591e0306feb3d3a19b42dd73b345eb731777c90ec69510642cd"
      end
    end
  end

  def install
    root = libexec/"kingstack-root"
    root.install Dir["*", ".release-tag"]
    (root/"target/release").mkpath
    resource("binary").stage do
      bin_file = Dir["kingstack-*"].first || Dir["*"].reject { |f| File.directory?(f) }.first
      cp bin_file, root/"target/release/kingstack"
      chmod 0755, root/"target/release/kingstack"
    end
    (root/"target/release/.release-tag").write("v1.0.0\n")

    (bin/"kingstack").write <<~SH
      #!/bin/sh
      set -eu
      if [ -z "${KINGSTACK_ROOT:-}" ]; then
        export KINGSTACK_ROOT="#{libexec}/kingstack-root"
      fi
      exec "#{libexec}/kingstack-root/target/release/kingstack" "$@"
    SH
    chmod 0755, bin/"kingstack"
  end

  def caveats
    <<~EOS
      Clone pinned public upstreams and initialize ~/.kingstack:
        #{opt_libexec}/kingstack-root/scripts/install.sh --upstreams-only
        kingstack setup
    EOS
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/kingstack --version")
    assert_match "kingstack", shell_output("#{bin}/kingstack --help")
  end
end
