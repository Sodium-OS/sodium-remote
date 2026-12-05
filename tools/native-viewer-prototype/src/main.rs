// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
use sodium_mf_probe::{access_units, fixture::CLIP};
#[cfg(windows)]
mod mf;
fn run() -> Result<(), String> {
    let args: Vec<_> = std::env::args_os().skip(1).collect();
    if args.len() != 1 {
        return Err("usage: sodium-mf-probe --inspect | --self-test | --gpu-surfaces".into());
    }
    let aus = access_units(CLIP).map_err(str::to_owned)?;
    if args[0] == "--inspect" {
        println!(
            "H.264 Annex B: {} compressed bytes, {} access units; {} IDR, {} non-IDR",
            CLIP.len(),
            aus.len(),
            aus.iter().filter(|a| a.idr).count(),
            aus.iter().filter(|a| !a.idr).count()
        );
        return Ok(());
    }
    if args[0] != "--self-test" && args[0] != "--gpu-surfaces" {
        return Err("usage: sodium-mf-probe --inspect | --self-test | --gpu-surfaces".into());
    }
    #[cfg(windows)]
    {
        mf::run(&aus, args[0] == "--gpu-surfaces")
    }
    #[cfg(not(windows))]
    {
        Err("Media Foundation decode requires Windows; use --inspect for the portable check".into())
    }
}
fn main() -> std::process::ExitCode {
    match run() {
        Ok(()) => std::process::ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("FAIL: {e}");
            std::process::ExitCode::FAILURE
        }
    }
}
