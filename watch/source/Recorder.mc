import Toybox.Activity;
import Toybox.ActivityRecording;
import Toybox.FitContributor;
import Toybox.Lang;

// FIT activity with developer fields. The watch itself decides how often
// records are written (every second or Smart Recording); the "update
// interval" setting only controls how often these fields are refreshed.
// Strings are not allowed in RECORD messages, so the zone is recorded as a
// number (index into the zone list + 1, 0 = none) and the list of zone ids
// goes into the SESSION message.
class Recorder {
    const F_GPS_ALT = 0;
    const F_CABIN_ALT = 1;
    const F_PHASE = 2;
    const F_ZONE = 3;
    const F_EST = 4;
    const F_ZONE_IDS = 5;
    const F_DATA_DATE = 6;
    const F_MAX_ALT = 7;
    const F_ZONES = 8;
    const F_CITIES = 9;
    const F_COUNTRIES = 10;
    const F_SOURCE = 11;
    const ZONE_IDS_MAX = 160;   // bytes, incl. terminator (256 bytes per message for the app)

    hidden var _session as ActivityRecording.Session?;
    hidden var _gpsAlt as FitContributor.Field?;
    hidden var _cabin as FitContributor.Field?;
    hidden var _phase as FitContributor.Field?;
    hidden var _zone as FitContributor.Field?;
    hidden var _est as FitContributor.Field?;
    hidden var _zoneIds as FitContributor.Field?;
    hidden var _dataDate as FitContributor.Field?;
    hidden var _maxAlt as FitContributor.Field?;
    hidden var _nZones as FitContributor.Field?;
    hidden var _nCities as FitContributor.Field?;
    hidden var _nCountries as FitContributor.Field?;
    hidden var _source as FitContributor.Field?;
    hidden var _secs as Number = 0;

    function initialize() {
    }

    function isRecording() as Boolean {
        return _session != null && (_session as ActivityRecording.Session).isRecording();
    }

    function start() as Void {
        if (_session == null) {
            var s = ActivityRecording.createSession({
                :name => "Flight",
                :sport => Activity.SPORT_FLYING,
                :subSport => Activity.SUB_SPORT_GENERIC
            });
            _gpsAlt = s.createField("gps_altitude", F_GPS_ALT, FitContributor.DATA_TYPE_FLOAT,
                {:mesgType => FitContributor.MESG_TYPE_RECORD, :units => "m"});
            _cabin = s.createField("cabin_altitude", F_CABIN_ALT, FitContributor.DATA_TYPE_FLOAT,
                {:mesgType => FitContributor.MESG_TYPE_RECORD, :units => "ft"});
            _phase = s.createField("flight_phase", F_PHASE, FitContributor.DATA_TYPE_UINT8,
                {:mesgType => FitContributor.MESG_TYPE_RECORD});
            _zone = s.createField("zone_index", F_ZONE, FitContributor.DATA_TYPE_UINT16,
                {:mesgType => FitContributor.MESG_TYPE_RECORD});
            _est = s.createField("position_estimated", F_EST, FitContributor.DATA_TYPE_UINT8,
                {:mesgType => FitContributor.MESG_TYPE_RECORD});
            _zoneIds = s.createField("zone_ids", F_ZONE_IDS, FitContributor.DATA_TYPE_STRING,
                {:mesgType => FitContributor.MESG_TYPE_SESSION, :count => ZONE_IDS_MAX});
            _dataDate = s.createField("zone_data_date", F_DATA_DATE, FitContributor.DATA_TYPE_STRING,
                {:mesgType => FitContributor.MESG_TYPE_SESSION, :count => 12});
            _maxAlt = s.createField("max_gps_altitude", F_MAX_ALT, FitContributor.DATA_TYPE_FLOAT,
                {:mesgType => FitContributor.MESG_TYPE_SESSION, :units => "m"});
            _nZones = s.createField("zones_entered", F_ZONES, FitContributor.DATA_TYPE_UINT16,
                {:mesgType => FitContributor.MESG_TYPE_SESSION});
            _nCities = s.createField("cities_passed", F_CITIES, FitContributor.DATA_TYPE_UINT16,
                {:mesgType => FitContributor.MESG_TYPE_SESSION});
            _nCountries = s.createField("countries", F_COUNTRIES, FitContributor.DATA_TYPE_UINT8,
                {:mesgType => FitContributor.MESG_TYPE_SESSION});
            // 0 watch GPS, 1 phone GPS, 2 dead reckoning, 3 route estimate
            _source = s.createField("position_source", F_SOURCE, FitContributor.DATA_TYPE_UINT8,
                {:mesgType => FitContributor.MESG_TYPE_RECORD});
            _session = s;
        }
        (_session as ActivityRecording.Session).start();
    }

    function pause() as Void {
        if (isRecording()) { (_session as ActivityRecording.Session).stop(); }
    }

    function lap() as Void {
        if (_session != null) { (_session as ActivityRecording.Session).addLap(); }
    }

    // Once a second; fields are refreshed every intervalS seconds.
    function update(s as FlightState, zoneIndex as Number, intervalS as Number) as Void {
        if (!isRecording()) { return; }
        _secs++;
        if (_secs % (intervalS < 1 ? 1 : intervalS) != 0) { return; }
        if (s.hasAlt) { (_gpsAlt as FitContributor.Field).setData(s.gpsAltM); }
        if (s.hasCabin) { (_cabin as FitContributor.Field).setData(s.cabinFt); }
        (_phase as FitContributor.Field).setData(s.phase as Number);
        (_zone as FitContributor.Field).setData(zoneIndex);
        (_est as FitContributor.Field).setData(s.estimated ? 1 : 0);
        (_source as FitContributor.Field).setData(positionSource(s) as Number);
    }

    // Session-level summary, written when the activity is saved.
    function setSummary(zoneIds as String, dataDate as String, s as FlightState) as Void {
        if (_session == null) { return; }
        (_maxAlt as FitContributor.Field).setData(s.maxAltM);
        (_nZones as FitContributor.Field).setData(s.zonesEntered);
        (_nCities as FitContributor.Field).setData(s.citiesPassed);
        (_nCountries as FitContributor.Field).setData(s.countriesSeen);
        if (zoneIds.length() > ZONE_IDS_MAX - 1) { zoneIds = zoneIds.substring(0, ZONE_IDS_MAX - 1); }
        (_zoneIds as FitContributor.Field).setData(zoneIds);
        (_dataDate as FitContributor.Field).setData(dataDate);
    }

    function save() as Void {
        if (_session == null) { return; }
        var s = _session as ActivityRecording.Session;
        if (s.isRecording()) { s.stop(); }
        s.save();
        _session = null;
    }

    function discard() as Void {
        if (_session == null) { return; }
        var s = _session as ActivityRecording.Session;
        if (s.isRecording()) { s.stop(); }
        s.discard();
        _session = null;
    }
}
