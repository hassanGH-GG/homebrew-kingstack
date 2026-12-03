class Kingstack < Formula
  desc "Keep Claude Code, Codex, Cursor, Muse, OpenCode, and Antigravity on one set of rules"
  homepage "https://github.com/hassanGH-GG/kingstack"
  version "1.2.0"
  license "MIT"

  url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.2.0/kingstack-bundle-v1.2.0.tar.gz"
  sha256 "b81801e0f5240ad2eaa76c33eb68ce4bcfc55a63b070f9899568425daf1a9d8a"

  on_macos do
    on_arm do
      resource "binary" do
        url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.2.0/kingstack-darwin-arm64"
        sha256 "6b45292b21f5e0f69a5b5362b6c41c7ec4f92b73260b0f78351e20e7bdc1aae5"
      end
    end
    on_intel do
      resource "binary" do
        url "https://github.com/hassanGH-GG/homebrew-kingstack/releases/download/v1.2.0/kingstack-darwin-x86_64"
        sha256 "234d72bbe995625b7a3cac7338827ca12346a0cd62a46f3779c2882e2329ad9f"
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
