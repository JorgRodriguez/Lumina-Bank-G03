terraform {
  required_version = ">= 1.5"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = ">= 6.0, < 8.0"
    }
  }
}

variable "project_id" {
  type        = string
  description = "ID del proyecto GCP exclusivo del laboratorio del grupo."
}

variable "gold_viewer" {
  type        = string
  description = "Principal para prueba de sólo lectura, user:correo o group:correo. Vacío omite la asignación."
  default     = ""
}

provider "google" {
  project = var.project_id
  region  = "us-central1"
}

locals {
  location = "US"
  labels   = { environment = "lab", workload = "lumina" }
  types    = { event_time = "TIMESTAMP", amount_cents = "INTEGER", schema_version = "INTEGER" }
  event_fields = [
    for field in ["event_id", "event_time", "entity_id", "district_id", "account_token",
      "operation", "currency", "amount_cents", "schema_version"] :
    { name = field, type = lookup(local.types, field, "STRING"), mode = "NULLABLE" }
  ]
}

resource "google_project_service" "api" {
  for_each           = toset(["bigquery.googleapis.com", "pubsub.googleapis.com", "storage.googleapis.com"])
  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}

data "google_project" "lab" {
  project_id = var.project_id
}

resource "google_storage_bucket" "bronze" {
  name                        = "${var.project_id}-lumina-bronze"
  project                     = var.project_id
  location                    = "us-central1"
  storage_class               = "STANDARD"
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false
  labels                      = local.labels

  lifecycle_rule {
    condition {
      age = 30
    }
    action {
      type = "Delete"
    }
  }

  depends_on = [google_project_service.api]
}

resource "google_bigquery_dataset" "layer" {
  for_each                    = toset(["bronze", "silver", "gold"])
  project                     = var.project_id
  dataset_id                  = "lumina_${each.key}"
  location                    = local.location
  default_table_expiration_ms = 2592000000
  delete_contents_on_destroy  = false
  labels                      = local.labels
  depends_on                  = [google_project_service.api]
}

resource "google_bigquery_table" "stream" {
  project             = var.project_id
  dataset_id          = google_bigquery_dataset.layer["bronze"].dataset_id
  table_id            = "events_stream"
  schema              = jsonencode(local.event_fields)
  deletion_protection = true

  time_partitioning {
    type  = "DAY"
    field = "event_time"
  }
}

resource "google_pubsub_topic" "stream" {
  project    = var.project_id
  name       = "lumina-lab-transactions"
  labels     = local.labels
  depends_on = [google_project_service.api]
}

resource "google_bigquery_table_iam_member" "pubsub_writer" {
  project    = var.project_id
  dataset_id = google_bigquery_table.stream.dataset_id
  table_id   = google_bigquery_table.stream.table_id
  role       = "roles/bigquery.dataEditor"
  member     = "serviceAccount:service-${data.google_project.lab.number}@gcp-sa-pubsub.iam.gserviceaccount.com"
  depends_on = [google_pubsub_topic.stream]
}

resource "google_pubsub_subscription" "stream_to_bq" {
  project                    = var.project_id
  name                       = "lumina-lab-to-bigquery"
  topic                      = google_pubsub_topic.stream.id
  labels                     = local.labels
  message_retention_duration = "86400s"

  bigquery_config {
    table               = "${var.project_id}.${google_bigquery_table.stream.dataset_id}.${google_bigquery_table.stream.table_id}"
    use_table_schema    = true
    drop_unknown_fields = false
    write_metadata      = false
  }

  depends_on = [google_bigquery_table_iam_member.pubsub_writer]
}

resource "google_bigquery_dataset_iam_member" "gold_reader" {
  count      = var.gold_viewer == "" ? 0 : 1
  project    = var.project_id
  dataset_id = google_bigquery_dataset.layer["gold"].dataset_id
  role       = "roles/bigquery.dataViewer"
  member     = var.gold_viewer
}

resource "google_project_iam_member" "gold_query" {
  count   = var.gold_viewer == "" ? 0 : 1
  project = var.project_id
  role    = "roles/bigquery.jobUser"
  member  = var.gold_viewer
}

output "bucket" {
  value = google_storage_bucket.bronze.name
}

output "stream_table" {
  value = "${var.project_id}.${google_bigquery_table.stream.dataset_id}.${google_bigquery_table.stream.table_id}"
}

