use clap::Parser;
use std::process::ExitCode;
use veles_core::{
    cli::main::{Cli, Command, configure_logging},
    core::configuration::LogLevel,
    error::ErrorCode,
    speech::adapters::gigaam::worker,
};
fn main() -> ExitCode {
    if std::env::args_os()
        .skip(1)
        .eq([std::ffi::OsString::from("--version")])
    {
        use std::io::Write;
        return if writeln!(std::io::stdout().lock(), "{}", env!("CARGO_PKG_VERSION")).is_ok() {
            ExitCode::SUCCESS
        } else {
            ExitCode::FAILURE
        };
    }
    let cli = Cli::parse();
    let model_command = matches!(
        &cli.command,
        Command::CheckModels { .. }
            | Command::PrepareModels {
                output_format: veles_core::cli::main::OutputFormat::Json,
                ..
            }
    );
    if let Command::DiarizationWorker {
        audio_path,
        segmentation,
        embedding,
        threads,
        parent_pid,
    } = &cli.command
    {
        configure_logging(LogLevel::INFO);
        #[cfg(unix)]
        let _parent_watch = match parent_pid
            .map(veles_core::speech::adapters::process::ParentWatch::start)
            .transpose()
        {
            Ok(watch) => watch,
            Err(error) => {
                tracing::error!(error=?error,"Ошибка наблюдения за Core");
                return ExitCode::FAILURE;
            }
        };
        #[cfg(not(unix))]
        let _ = parent_pid;
        return match veles_core::speech::adapters::diarization::worker::run(
            audio_path,
            segmentation,
            embedding,
            *threads,
        ) {
            Ok(()) => ExitCode::SUCCESS,
            Err(error) => {
                tracing::error!(error=?error,"Ошибка worker диаризации");
                ExitCode::FAILURE
            }
        };
    }
    if let Command::GigaamWorker {
        model_path,
        threads,
    } = cli.command
    {
        configure_logging(LogLevel::INFO);
        if let Err(error) = worker::run(&model_path, threads) {
            tracing::error!(error=?error,"Ошибка GigaAM worker");
            return ExitCode::FAILURE;
        }
        return ExitCode::SUCCESS;
    }
    let runtime = match tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
    {
        Ok(runtime) => runtime,
        Err(error) => {
            configure_logging(LogLevel::ERROR);
            tracing::error!("Не удалось запустить runtime: {error}");
            return ExitCode::FAILURE;
        }
    };
    let result = runtime.block_on(veles_core::cli::main::run(cli.command));
    runtime.shutdown_timeout(std::time::Duration::from_secs(2));
    match result {
        Ok(code) => ExitCode::from(code as u8),
        Err(error) => {
            configure_logging(LogLevel::ERROR);
            if error.code == ErrorCode::Configuration {
                tracing::error!("{error}");
            } else {
                tracing::error!(error=?error, "Ошибка Core");
            }
            if model_command {
                return ExitCode::from(
                    veles_core::artifacts::failure::PreparationFailure::from_core(&error)
                        .exit_code(),
                );
            }
            ExitCode::from(if error.code == ErrorCode::Cancelled {
                130
            } else {
                1
            })
        }
    }
}
