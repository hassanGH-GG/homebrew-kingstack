class Kingstack < Formula
  desc "Keep Claude Code, Codex, Cursor, Muse, OpenCode, and Antigravity on one set of rules"
  homepage "https://github.com/hassanGH-GG/kingstack"
  version "1.0.1"
  license "MIT"

  url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.0.1/kingstack-bundle-v1.0.1.tar.gz"
  sha256 "9605c79124347b7069cfd1c20c71c9ee872bd5793583bdd6772adb23908c7244"

  on_macos do
    on_arm do
      resource "binary" do
        url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.0.1/kingstack-darwin-arm64"
        sha256 "de2f196bac3692e572df3b42fc3fd421c70232b5743a7b72beffb57f4e2bee99"
      end
    end
    on_intel do
      resource "binary" do
        url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.0.1/kingstack-darwin-x86_64"
        sha256 "7ba03817f02dee3ea1d313147d313a5ba304de902533af49c11a714c83fc914d"
      end
    end
  end

  on_linux do
    on_arm do
      resource "binary" do
        url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.0.1/kingstack-linux-aarch64"
        sha256 "391bfe768c244d68e43c04a636d2ec30310f273a73ea1c0c06db9386e0508d0f"
      end
    end
    on_intel do
      resource "binary" do
        url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.0.1/kingstack-linux-x86_64"
        sha256 "28f8a1310032e725bbd18cd73f2b6b5386070ad67ba11fa7ed6fe078f59f6102"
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
    (root/"target/release/.release-tag").write("v1.0.1\n")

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
