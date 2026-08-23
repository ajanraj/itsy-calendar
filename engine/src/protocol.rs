use serde::{Deserialize, Serialize};

pub const PROTOCOL: u32 = 1;

#[derive(Debug, Deserialize)]
#[serde(tag = "op", rename_all = "camelCase")]
pub enum Request {
    Doctor {
        protocol: u32,
        #[serde(rename = "storeRoots")]
        store_roots: Vec<String>,
    },
    Snapshot {
        protocol: u32,
        #[serde(rename = "storeRoots")]
        store_roots: Vec<String>,
        #[serde(rename = "calendarIds")]
        calendar_ids: Option<Vec<String>>,
        range: Range,
    },
    Apply {
        protocol: u32,
        #[serde(rename = "storeRoots")]
        store_roots: Vec<String>,
        mutation: Mutation,
    },
    Manage {
        protocol: u32,
        #[serde(rename = "storeRoot")]
        store_root: String,
        action: ManageAction,
    },
}

impl Request {
    pub fn protocol(&self) -> u32 {
        match self {
            Self::Doctor { protocol, .. }
            | Self::Snapshot { protocol, .. }
            | Self::Apply { protocol, .. }
            | Self::Manage { protocol, .. } => *protocol,
        }
    }
}

#[derive(Debug, Deserialize)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum ManageAction {
    EnsureDefault,
    CreateCalendar { name: String },
    AddSubscription { name: String, url: String },
    SyncSubscriptions,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Range {
    pub start: String,
    pub end: String,
}

#[derive(Debug, Deserialize)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum Mutation {
    Create {
        #[serde(rename = "calendarId")]
        calendar_id: String,
        event: CreateEvent,
    },
    Delete {
        #[serde(rename = "calendarId")]
        calendar_id: String,
        #[serde(rename = "itemId")]
        item_id: String,
        uid: String,
        #[serde(rename = "recurrenceId")]
        recurrence_id: Option<String>,
        scope: DeleteScope,
    },
}

#[derive(Debug, Clone, Copy, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum DeleteScope {
    Occurrence,
    Future,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CreateEvent {
    pub title: String,
    pub start: CalendarValue,
    pub end: CalendarValue,
    #[serde(default)]
    pub location: String,
    pub url: Option<String>,
    #[serde(default)]
    pub notes: String,
    pub recurrence: Option<CreateRecurrence>,
    pub alarm_minutes_before: Option<u32>,
}

#[derive(Debug, Clone, Deserialize, Serialize, PartialEq, Eq)]
#[serde(tag = "kind", rename_all = "kebab-case")]
pub enum CalendarValue {
    Date { value: String },
    DateTime { value: String, tzid: Option<String> },
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CreateRecurrence {
    pub frequency: Frequency,
    pub interval: u16,
    pub until: Option<String>,
}

#[derive(Debug, Clone, Copy, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Frequency {
    Daily,
    Weekly,
    Monthly,
    Yearly,
}

impl Frequency {
    pub fn as_ical(self) -> &'static str {
        match self {
            Self::Daily => "DAILY",
            Self::Weekly => "WEEKLY",
            Self::Monthly => "MONTHLY",
            Self::Yearly => "YEARLY",
        }
    }
}

#[derive(Debug, Serialize)]
pub struct Envelope {
    pub protocol: u32,
    pub ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub data: Option<serde_json::Value>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<EngineError>,
}

impl Envelope {
    pub fn success(data: serde_json::Value) -> Self {
        Self {
            protocol: PROTOCOL,
            ok: true,
            data: Some(data),
            error: None,
        }
    }

    pub fn failure(error: EngineError) -> Self {
        Self {
            protocol: PROTOCOL,
            ok: false,
            data: None,
            error: Some(error),
        }
    }
}

#[derive(Debug, Serialize)]
pub struct EngineError {
    pub code: &'static str,
    pub message: String,
    pub retryable: bool,
}

impl EngineError {
    pub fn invalid(message: impl Into<String>) -> Self {
        Self {
            code: "invalid_request",
            message: message.into(),
            retryable: false,
        }
    }

    pub fn new(code: &'static str, message: impl Into<String>, retryable: bool) -> Self {
        Self {
            code,
            message: message.into(),
            retryable,
        }
    }
}
