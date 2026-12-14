cask "cadence" do
  version "1.0.0"
  sha256 :no_check

  url "https://github.com/lekt9/cadence/releases/download/v#{version}/Cadence-#{version}-arm64.zip"
  name "Cadence"
  desc "100% local Apple Silicon MLX voice input method for macOS"
  homepage "https://github.com/lekt9/cadence"

  depends_on arch: :arm64
  depends_on macos: ">= :sonoma"

  app "Cadence.app"

  caveats <<~EOS
    Cadence runs 100% locally on Apple Silicon using MLX.
    Hold Right Option in any app to dictate, and grant Microphone + Accessibility permissions when prompted.
  EOS
end
