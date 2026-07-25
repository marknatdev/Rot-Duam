from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="ROTDUAM_")

    db_dsn: str = "postgresql://rotduam:rotduam@localhost:5432/rotduam"
    redis_dsn: str = "redis://localhost:6379/0"
    gtfs_static_url: str = "https://blues3.transitpdf.com/files/uran/improved-gtfs-namtang.zip"
    gtfs_data_dir: str = "/data/gtfs"
    log_level: str = "INFO"
    scrape_interval_bts_sec: int = 30
    scrape_interval_bus_sec: int = 30
    scrape_interval_mrt_sec: int = 30
    scrape_interval_boat_sec: int = 60
    scrape_interval_van_sec: int = 60
    scrape_interval_bus_routes_sec: int = 3600
    scrape_interval_static_sec: int = 86400
    via_bus_van_agency_ids: str = "van"
    api_host: str = "0.0.0.0"
    api_port: int = 8080
    eta_model_artifact: str | None = None
    eta_model_statuses: str = "promoted"
    eta_enabled_routes: str = ""
    eta_enabled_operators: str = ""
    eta_enabled_modes: str = ""
    eta_retention_job_hours: int = 24
    eta_raw_observations_retention_days: int = 30
    eta_predictions_retention_days: int = 90
    eta_labels_retention_days: int = 365
    eta_quarantine_retention_days: int = 30


settings = Settings()
