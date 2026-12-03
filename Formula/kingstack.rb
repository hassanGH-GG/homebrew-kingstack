class Kingstack < Formula
  desc "Keep Claude Code, Codex, Cursor, Muse, OpenCode, and Antigravity on one set of rules"
  homepage "https://github.com/hassanGH-GG/kingstack"
  version "1.1.0"
  license "MIT"

  url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.1.0/kingstack-bundle-v1.1.0.tar.gz"
  sha256 "f6dfecf6d09e8993494b173c7230e51eeccb39316d22247bc04525089cff2082"

  on_macos do
    on_arm do
      resource "binary" do
        url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.1.0/kingstack-darwin-arm64"
        sha256 "03cc93e910fdf256bef18a106aacea5f9549445e103e98335eb491930f0f0a66"
      end
    end
    on_intel do
      resource "binary" do
        url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.1.0/kingstack-darwin-x86_64"
        sha256 "d5259c96c8e1b7efeff0e562e063b9dce404dac9009a363872c4d0338ef5d290"
      end
    end
  end

  on_linux do
    on_arm do
      resource "binary" do
        url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.1.0/kingstack-linux-aarch64"
        sha256 "1816e9ca539b08e7da888eab3c6ca2d32190fd141fd44b779c806b03656bffd1"
      end
    end
    on_intel do
      resource "binary" do
        url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.1.0/kingstack-linux-x86_64"
        sha256 "288db4654c4e1a50db5e0d7c8b18297d4957e24e47d190b3789b55bbd66ef8b8"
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
    (root/"target/release/.release-tag").write("v1.1.0\n")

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
