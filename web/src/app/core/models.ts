export interface Me {
  username: string;
  display_name: string;
  role: 'ADMIN' | 'MANAGER';
  timezone: string;
  map: { tile_url: string; attribution: string };
  regions: { region_id: string; region_name: string }[];
  engineers: { engineer_id: string; display_name: string; employee_code: string }[];
  alert_types: string[];
  event_labels: Record<string, string>;
}

/** What the user picked on screen. Undefined fields are not sent. */
export interface Filters {
  engineer_id?: string;
  region_id?: string;
  from_date?: string;
  to_date?: string;
  month?: string;
  status?: string;
  kind?: string;
  code?: string;
  period?: Period;
}

export type Period = 'day' | 'week' | 'month';

export interface Page<T> {
  total: number;
  items: T[];
  total_distance_m?: number;
  max_distance_m?: number;
}

interface Person {
  engineer_id: string;
  engineer: string;
  employee_code: string;
  region: string | null;
}

export interface DeviceRow extends Person {
  status: 'TRACKING' | 'SILENT' | 'NOT_TRACKING' | 'NO_DEVICE';
  device_id: string | null;
  manufacturer: string | null;
  model: string | null;
  android_version: string | null;
  app_version: string | null;
  battery_percent: number | null;
  pending_records: number | null;
  last_seen_at: string | null;
  last_sync_at: string | null;
  today_distance_m: number;
  open_alerts: number;
}

/** A row of any of the four reports; each report fills the fields it has. */
export interface ReportRow extends Person {
  date: string;
  days: number;
  engineers: number;
  distance_m: number;
  device: string;
  success_rate: number | null;
  battery_used_percent: number | null;
  valid_points: number;
  rejected_points: number;
}

export interface AlertRow extends Person {
  alert_id: string;
  /** The trip it happened in, if any. */
  session_id: string | null;
  occurred_at: string;
  received_at: string;
  device: string;
  alert_type: string;
  severity: 'HIGH' | 'MEDIUM';
  source_type: 'CONFIRMED' | 'INFERRED';
  delayed: boolean;
  status: 'OPEN' | 'ACKNOWLEDGED';
  acknowledged_at: string | null;
  acknowledged_by: string | null;
}

export interface LogRow extends Person {
  log_id: string;
  kind: 'ACTIVITY' | 'APPLICATION';
  occurred_at: string;
  received_at: string;
  code: string;
  severity: string | null;
  source: 'CONFIRMED' | 'INFERRED' | null;
  message: string | null;
  details: Record<string, unknown>;
  device: string;
}

export interface RoutePoint {
  session_id: string;
  event_time: string;
  latitude: number;
  longitude: number;
  accuracy_m: number | null;
  speed_mps: number | null;
  battery_percent: number | null;
  status: 'PENDING' | 'ACCEPTED' | 'REJECTED' | 'LOW_CONFIDENCE';
  reason: string | null;
  segment_distance_m: number;
  gap_before: boolean;
  /** Where the smooth line of a walk or run has this point. Not sent by older servers. */
  line?: [number, number] | null;
}

export interface Route {
  distance_m: number;
  /** Those with points on the day, in time order. */
  trips: TripRow[];
  points: RoutePoint[];
  stops: StopRow[];
}

/** Where a phone stayed for a while. Not proof that a customer was visited. */
export interface StopRow {
  session_id: string;
  started_at: string;
  ended_at: string;
  latitude: number;
  longitude: number;
}

export type LiveStatus = 'MOVING' | 'STOPPED' | 'OFFLINE' | 'NOT_TRACKING';

/** An engineer's latest usable position; the fields about it are null if there never was one. */
export interface LiveRow extends Person {
  status: LiveStatus;
  /** The position is current. If not, it is only where the engineer was last seen. */
  live: boolean;
  /** The phone is in touch, although it may have no usable location. */
  connected: boolean;
  interval_seconds: number | null;
  recorded_at: string | null;
  latitude: number | null;
  longitude: number | null;
  speed_mps: number | null;
  battery_percent: number | null;
  today_distance_m: number;
  photo_id: string | null;
  /** The trip in progress; null while not tracking. */
  trip_id: string | null;
  trip_name: string | null;
  trip_started_at: string | null;
}

/** A row of the activity reports. Those by day, engineer and region fill the fields they have. */
export interface ActivityRow extends Person {
  date: string;
  period: string;
  days: number;
  engineers: number;
  distance_m: number;
  success_rate: number | null;
  started_at: string | null;
  ended_at: string | null;
  /** Null until the day has been worked out, about a minute after its points arrived. */
  travel_seconds: number | null;
  stopped_seconds: number | null;
  stop_count: number | null;
  longest_stop_seconds: number | null;
  gap_count: number | null;
  gap_seconds: number | null;
  long_stop: boolean;
  repeated_route: boolean;
  low_coverage: boolean;
  long_stop_days: number;
  repeated_route_days: number;
  low_coverage_days: number;
}

/** One Start and Stop of tracking in the app. */
export interface TripRow extends Person {
  trip_id: string;
  name: string;
  device: string;
  started_at: string;
  /** Null until the phone has reported the stop. */
  ended_at: string | null;
  status: 'ACTIVE' | 'ENDED';
  interval_seconds: number;
  /** Null for trips from older app versions, which did not ask. */
  travel_mode: TravelMode | null;
  distance_m: number;
}

export type TravelMode = 'WALKING' | 'RUNNING' | 'DRIVING';

/** A trip's route on roads and paths, where they were found. */
export interface RoadRoute {
  lines: [number, number][][];
  /** For each line: on roads and paths, or between recorded points. */
  kinds: ('MATCHED' | 'GPS')[];
  /** Null if the server does not match this trip. */
  matching: Matching | null;
}

export interface Matching {
  status: 'PENDING' | 'MATCHED' | 'PARTLY_MATCHED' | 'NOT_MATCHED' | 'FAILED';
  /** The finished trip was matched as a whole. */
  final: boolean;
  distance_m: number;
  matched_distance_m: number;
  matched_at: string | null;
  error: string | null;
}

export interface TripPhoto {
  photo_id: string;
  width: number;
  height: number;
  uploaded_at: string;
}

export interface Trip extends TripRow {
  points: RoutePoint[];
  photos: TripPhoto[];
}

export interface UserRow {
  user_id: string;
  username: string;
  display_name: string;
  role: 'ENGINEER' | 'MANAGER' | 'ADMIN' | null;
  status: 'ACTIVE' | 'DISABLED';
  employee_code: string | null;
  engineer_type: 'SALES' | 'SERVICE' | null;
  region_id: string | null;
  region_ids: string[];
}

export interface RegionRow {
  region_id: string;
  region_code: string;
  region_name: string;
  parent_region_id: string | null;
}

/** Any phone ever registered. The engineers table lists active ones only. */
export interface PhoneRow {
  device_id: string;
  engineer: string;
  employee_code: string;
  manufacturer: string;
  model: string;
  android_version: string;
  app_version: string;
  registered_at: string;
  last_seen_at: string | null;
  pending_records: number | null;
  status: 'ACTIVE' | 'REVOKED';
}

export interface TrackingPolicy {
  interval_seconds: number;
  max_accuracy_m: number;
  stationary_radius_m: number;
  max_speed_mps: number;
  gap_threshold_seconds: number;
  foot_interval_seconds: number;
  walking_max_speed_mps: number;
  running_max_speed_mps: number;
  foot_gap_threshold_seconds: number;
  heartbeat_timeout_seconds: number;
  max_future_skew_seconds: number;
  stop_radius_m: number;
  stop_seconds: number;
  long_stop_seconds: number;
  low_coverage_percent: number;
  repeated_route_percent: number;
}
