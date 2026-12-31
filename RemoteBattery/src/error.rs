//! The one error type: the step that failed, what went wrong in words, and the kind of
//! failure, which decides the advice added to the message and whether the app tries again.

use idevice::IdeviceError;
use std::fmt;
use std::io;
use std::time::Duration;
use tokio::time::{Instant, timeout_at};

pub(crate) type Result<T> = std::result::Result<T, Error>;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Kind {
    /// iOS refused the direct connection. The app then stops retrying by itself.
    Denied,
    /// Nothing answered through the loopback, as opposed to a device or pairing problem.
    NoLoopback,
    /// The device wants to be unlocked first.
    Locked,
    Other,
}

#[derive(Debug)]
pub(crate) struct Error {
    stage: Option<String>,
    cause: String,
    pub(crate) kind: Kind,
}

impl Error {
    /// A failure that belongs to no step of a connection.
    pub(crate) fn new(cause: impl Into<String>) -> Self {
        Self { stage: None, cause: cause.into(), kind: Kind::Other }
    }

    /// A search through every loopback that found nothing.
    pub(crate) fn no_loopback(cause: impl Into<String>) -> Self {
        Self { stage: None, cause: cause.into(), kind: Kind::NoLoopback }
    }

    pub(crate) fn at(stage: &str, route: Route, error: &IdeviceError) -> Self {
        Self { stage: Some(stage.into()), cause: describe(error), kind: Kind::of(route, error) }
    }
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        if let Some(stage) = &self.stage {
            write!(f, "{stage}: ")?;
        }
        f.write_str(&self.cause)?;
        f.write_str(match self.kind {
            Kind::NoLoopback => {
                " (Remote Pairing needs a loopback that brings the connection back to this phone \
                 from another address, such as Surge iOS's WireGuard loopback module or a Surge \
                 Mac gateway)"
            }
            Kind::Locked => " (unlock the device and retry)",
            Kind::Denied | Kind::Other => "",
        })
    }
}

/// What a failed step can be blamed on.
#[derive(Debug, Clone, Copy)]
pub(crate) enum Route {
    /// Lockdown, over lo0 to this device's own address. A permission error is iOS refusing it.
    Direct,
    /// Remote Pairing, on a connection nothing has answered yet. A proxy's TUN accepts every
    /// TCP connect, so a rule that rejects the loopback shows up as an immediate EOF or reset
    /// in the first exchange rather than as a refused connect.
    Loopback,
    /// Remote Pairing, on a connection that has been answered: the loopback works.
    Answered,
}

impl Kind {
    fn of(route: Route, error: &IdeviceError) -> Self {
        // The Remote Pairing listener refuses a locked device in the text of its reply ("not
        // been unlocked recently"), so for that one the words are all there is to go by.
        if matches!(error, IdeviceError::DeviceLocked) || error.to_string().contains("unlocked") {
            return Self::Locked;
        }
        let IdeviceError::Socket(error) = error else { return Self::Other };
        match (route, error.kind()) {
            (Route::Direct, io::ErrorKind::PermissionDenied) => Self::Denied,
            // A malformed endpoint and a refusal by iOS are not the loopback's doing. The rest
            // is not listed by kind because a name that does not resolve has none of its own.
            (Route::Loopback, io::ErrorKind::InvalidInput | io::ErrorKind::PermissionDenied) => Self::Other,
            (Route::Loopback, _) => Self::NoLoopback,
            _ => Self::Other,
        }
    }
}

/// What went wrong, in words, down to the deepest cause. idevice prints every socket error as
/// "device socket io failed" and every TLS one as "TLS error", and keeps the cause (an eof, a
/// reset, an alert) in the source.
fn describe(error: &IdeviceError) -> String {
    let error: &(dyn std::error::Error + 'static) = match error {
        IdeviceError::InvalidHostID => return "pairing rejected (InvalidHostID)".into(),
        // Its detail is in neither the message nor the source.
        IdeviceError::InternalError(detail) => return format!("internal error: {detail}"),
        IdeviceError::Socket(error) => error,
        other => other,
    };
    let mut deepest = error;
    while let Some(source) = deepest.source() {
        deepest = source;
    }
    let (message, cause) = (error.to_string(), deepest.to_string());
    if message.contains(&cause) { message } else { format!("{message}: {cause}") }
}

/// The steps of one connection, all under one deadline: the total stays bounded however many
/// steps there are, and the one it runs out in is the one named.
#[derive(Clone, Copy)]
pub(crate) struct Steps {
    pub(crate) route: Route,
    pub(crate) deadline: Instant,
}

impl Steps {
    /// Steps that have `limit` from now, all of them together.
    pub(crate) fn new(route: Route, limit: Duration) -> Self {
        Self { route, deadline: Instant::now() + limit }
    }

    /// The same steps with at most `limit` from now.
    pub(crate) fn within(self, limit: Duration) -> Self {
        Self { deadline: self.deadline.min(Instant::now() + limit), ..self }
    }

    /// Runs one step, and names it if it fails or is cut off.
    pub(crate) async fn run<T, E: Into<IdeviceError>>(
        self,
        stage: &str,
        work: impl Future<Output = std::result::Result<T, E>>,
    ) -> Result<T> {
        let result = match timeout_at(self.deadline, work).await {
            Ok(result) => result.map_err(Into::into),
            Err(_) => Err(io::Error::new(io::ErrorKind::TimedOut, "timed out").into()),
        };
        result.map_err(|error| Error::at(stage, self.route, &error))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn socket(kind: io::ErrorKind) -> IdeviceError {
        io::Error::from(kind).into()
    }

    /// EPERM, as the sandbox returns it.
    fn refused_by_ios() -> IdeviceError {
        io::Error::from_raw_os_error(1).into()
    }

    #[test]
    fn a_failure_is_blamed_on_what_can_be_to_blame() {
        use io::ErrorKind::*;
        let unlock = || IdeviceError::UnexpectedResponse("Device has not been unlocked recently".into());
        let lookup = || IdeviceError::from(io::Error::other("failed to lookup address information"));
        for (route, error, kind) in [
            (Route::Direct, refused_by_ios(), Kind::Denied),
            (Route::Direct, socket(ConnectionRefused), Kind::Other),
            (Route::Direct, socket(UnexpectedEof), Kind::Other),
            (Route::Direct, IdeviceError::DeviceLocked, Kind::Locked),
            (Route::Direct, IdeviceError::InvalidHostID, Kind::Other),
            (Route::Loopback, socket(ConnectionRefused), Kind::NoLoopback),
            (Route::Loopback, socket(UnexpectedEof), Kind::NoLoopback),
            (Route::Loopback, socket(ConnectionReset), Kind::NoLoopback),
            (Route::Loopback, socket(TimedOut), Kind::NoLoopback),
            (Route::Loopback, lookup(), Kind::NoLoopback),
            (Route::Loopback, socket(InvalidInput), Kind::Other),
            // Only the direct route may stop the app from retrying.
            (Route::Loopback, refused_by_ios(), Kind::Other),
            (Route::Answered, refused_by_ios(), Kind::Other),
            // Something answered, just not in this protocol.
            (Route::Loopback, IdeviceError::Utf8Error, Kind::Other),
            (Route::Answered, socket(UnexpectedEof), Kind::Other),
            (Route::Answered, socket(ConnectionRefused), Kind::Other),
            (Route::Answered, unlock(), Kind::Locked),
        ] {
            assert_eq!(Kind::of(route, &error), kind, "{route:?} {error:?}");
        }
    }

    #[test]
    fn a_message_names_the_step_the_cause_and_what_to_do() {
        let at = |stage, route, error| Error::at(stage, route, &error).to_string();
        let eof = || IdeviceError::from(io::Error::new(io::ErrorKind::UnexpectedEof, "early eof"));

        let handshake = at("RP handshake", Route::Loopback, eof());
        assert!(handshake.starts_with("RP handshake: early eof (Remote Pairing needs a loopback "), "{handshake}");
        assert_eq!(at("RP pair-verify", Route::Answered, eof()), "RP pair-verify: early eof");

        let locked = IdeviceError::UnexpectedResponse("not been unlocked recently".into());
        let locked = at("RP tunnel listener", Route::Answered, locked);
        assert!(locked.ends_with("not been unlocked recently (unlock the device and retry)"), "{locked}");
        assert_eq!(
            at("Lockdown StartSession", Route::Direct, IdeviceError::InvalidHostID),
            "Lockdown StartSession: pairing rejected (InvalidHostID)"
        );
        assert_eq!(Error::new("no hosts").to_string(), "no hosts");
    }

    #[test]
    fn the_deepest_cause_is_always_shown() {
        // idevice's own words for this one are "io on plist", with the cause in the source.
        let plist = plist::from_bytes::<plist::Dictionary>(b"<plist><dict><key>").unwrap_err();
        let plist = describe(&plist.into());
        assert!(plist.starts_with("io on plist: ") && plist.len() > "io on plist: ".len(), "{plist}");
        assert_eq!(describe(&IdeviceError::InternalError("short record".into())), "internal error: short record");
        assert_eq!(describe(&socket(io::ErrorKind::BrokenPipe)), "broken pipe");
        let address = "tunnel".parse::<std::net::IpAddr>().unwrap_err();
        assert_eq!(describe(&address.into()), "cannot parse string as IpAddr: invalid IP address syntax");
    }

    #[test]
    fn a_denial_keeps_its_step_and_errno() {
        for stage in ["Lockdown TCP", "diagnostics_relay TCP"] {
            let error = Error::at(stage, Route::Direct, &refused_by_ios());
            assert_eq!(error.kind, Kind::Denied);
            let message = error.to_string();
            assert!(message.starts_with(stage) && message.contains("os error 1"), "{message}");
            assert!(!message.contains("pairing rejected"));
        }
        assert_eq!(Error::new("Permission denied").kind, Kind::Other);
    }

    #[tokio::test(start_paused = true)]
    async fn steps_share_one_deadline_and_the_one_it_ends_in_is_named() {
        let start = Instant::now();
        let steps = Steps::new(Route::Answered, Duration::from_secs(20));
        let takes = |seconds| async move {
            tokio::time::sleep(Duration::from_secs(seconds)).await;
            Ok::<_, io::Error>(())
        };
        steps.run("RP pair-verify", takes(15)).await.unwrap();
        let error = steps.run("RSD handshake", takes(15)).await.unwrap_err();
        assert_eq!(error.to_string(), "RSD handshake: timed out");
        assert_eq!(start.elapsed().as_secs(), 20);

        // A step can be given less than what is left, never more.
        let steps = Steps::new(Route::Loopback, Duration::from_secs(20));
        let error = steps.within(Duration::from_secs(4)).run("TCP connect", takes(60)).await.unwrap_err();
        assert_eq!((error.kind, start.elapsed().as_secs()), (Kind::NoLoopback, 24));
        assert_eq!(steps.within(Duration::from_secs(60)).deadline, steps.deadline);
    }
}
