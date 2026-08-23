mod engine;
mod ics;
mod management;
mod protocol;
mod store;

use std::io::{self, Read};

use protocol::{EngineError, Envelope, Request};

fn run(input: &str) -> Result<serde_json::Value, EngineError> {
    let request: Request = serde_json::from_str(input)
        .map_err(|error| EngineError::invalid(format!("invalid request JSON: {error}")))?;
    engine::handle(request)
}

fn main() {
    let mut input = String::new();
    let response = match io::stdin().read_to_string(&mut input) {
        Ok(_) => match run(&input) {
            Ok(data) => Envelope::success(data),
            Err(error) => Envelope::failure(error),
        },
        Err(error) => Envelope::failure(EngineError::invalid(format!(
            "could not read request: {error}"
        ))),
    };
    let failed = !response.ok;
    match serde_json::to_writer(io::stdout().lock(), &response) {
        Ok(()) => println!(),
        Err(error) => {
            eprintln!("could not write response: {error}");
            std::process::exit(2);
        }
    }
    if failed {
        std::process::exit(1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unsupported_protocol_is_an_enveloped_error() {
        let error = run(r#"{"protocol":2,"op":"doctor","storeRoots":[]}"#).unwrap_err();
        assert_eq!(error.code, "unsupported_protocol");
    }

    #[test]
    fn missing_required_field_is_invalid() {
        let error = run(r#"{"protocol":1,"op":"snapshot","storeRoots":[]}"#).unwrap_err();
        assert_eq!(error.code, "invalid_request");
    }

    #[test]
    fn unknown_fields_are_ignored() {
        run(r#"{"protocol":1,"op":"doctor","storeRoots":[],"newerClientField":true}"#).unwrap();
    }

    #[test]
    fn doctor_reports_a_real_iana_local_timezone() {
        let data = run(r#"{"protocol":1,"op":"doctor","storeRoots":[]}"#).unwrap();
        let timezone = data["localTimezone"].as_str().unwrap();
        assert!(timezone.parse::<chrono_tz::Tz>().is_ok(), "{timezone}");
    }
}
