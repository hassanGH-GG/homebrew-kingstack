class Kingstack < Formula
  desc "Keep Claude Code, Codex, Cursor, Muse, OpenCode, and Antigravity on one set of rules"
  homepage "https://github.com/hassanGH-GG/kingstack"
  version "1.1.1"
  license "MIT"

  url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.1.1/kingstack-bundle-v1.1.1.tar.gz"
  sha256 "4cecaef2ec79294a5e18d4b93fc9b1f0c9acac23409a0ce1ef5d64c93795ea12"

  on_macos do
    on_arm do
      resource "binary" do
        url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.1.1/kingstack-darwin-arm64"
        sha256 "a841fd1fbf2511bb1ed063f1f0f701b3c1d410037dd1456550f4e4a475bcd328"
      end
    end
    on_intel do
      resource "binary" do
        url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.1.1/kingstack-darwin-x86_64"
        sha256 "16cd71fafbca928472041cab0cdfa89318f474422c42245bc7cfb9a5d8e8e202"
      end
    end
  end

  on_linux do
    on_arm do
      resource "binary" do
        url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.1.1/kingstack-linux-aarch64"
        sha256 "403ee386097ff7a25ef270b668905ce2e542cbbe1cd69b05474fd1516a9112b4"
      end
    end
    on_intel do
      resource "binary" do
        url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.1.1/kingstack-linux-x86_64"
        sha256 "dfbbd41e5f90aa866595a386fce73e948ba4b439001ca22bb19186b8f93b1947"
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
    (root/"target/release/.release-tag").write("v1.1.1\n")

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
