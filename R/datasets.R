#' Send a query to list flights with pagination
#'
#' @param client A FlightClient object
#' @param criteria A list of criteria for the query
#' @return A Python iterator of FlightInfo objects
#' @keywords internal
#' @noRd
.list_flights <- function(client, criteria) {

  # Convert criteria to JSON and then to bytes
  json_str <- jsonlite::toJSON(criteria, auto_unbox = TRUE, null = "null")
  py_bytes <- reticulate::r_to_py(json_str)$encode("utf-8")

  options <- .get_flight_options()

  tryCatch({
    # Execute the query
    flights <- client$list_flights(py_bytes, options = options)
    return(flights)
  }, error = function(e) {
    parsed_error <- .parse_dataconnect_error(conditionMessage(e))
    .throw_dataconnect_error(parsed_error)
  })
}

#' Internal Reference Class for study environment metadata
#'
#' @field uuid UUID of the study environment
#' @field name Name of the study environment
#' @field oid OID of the study environment ("" when not provided by the server)
#' @field blinding_required Boolean indicating if blinding is required, or NULL when not provided
#' @keywords internal
#' @noRd
StudyEnvironment <- setRefClass(
  "StudyEnvironment",
  fields = list(
    uuid = "character",
    name = "character",
    oid = "character",
    blinding_required = "ANY"
  ),
  methods = list(
    initialize = function(uuid, name, oid, blinding_required = NULL) {
      if (missing(uuid) || is.null(uuid) || is.na(uuid) || trimws(as.character(uuid)) == "" || uuid == "ANY") {
        .self$uuid <<- ""
      } else {
        .self$uuid <<- as.character(uuid)
      }

      if (missing(name) || is.null(name) || is.na(name) || trimws(as.character(name)) == "" || name == "ANY") {
        .self$name <<- ""
      } else {
        .self$name <<- as.character(name)
      }

      if (missing(oid) || is.null(oid) || is.na(oid) || trimws(as.character(oid)) == "" || oid == "ANY") {
        .self$oid <<- ""
      } else {
        .self$oid <<- as.character(oid)
      }

      if (!is.null(blinding_required) &&
          (!is.logical(blinding_required) ||
             length(blinding_required) != 1L ||
             is.na(blinding_required))) {
        stop("blinding_required must be TRUE, FALSE, or NULL")
      }
      .self$blinding_required <<- blinding_required
    }
  )
)

#' Extract data from a FlightInfo object
#'
#' @param info A FlightInfo object
#' @return A list containing the extracted data
#' @keywords internal
#' @noRd
.extract_data <- function(info, simplify_data_frame = TRUE) {
  if (is.null(info) || !inherits(info, "python.builtin.object")) {
    return(NULL)
  }

  tryCatch({
    # Extract the first endpoint
    endpoint <- info$endpoints[[1]]

    # Get the ticket
    ticket <- endpoint$ticket$ticket

    # Decode the ticket
    ticket_raw <- reticulate::py_to_r(ticket$decode("utf-8"))

    # Parse the JSON
    ticket_data <- jsonlite::fromJSON(ticket_raw, simplifyDataFrame = simplify_data_frame)

    return(ticket_data)
  }, error = function(e) {
    warning("Error extracting flight data: ", conditionMessage(e))
    return(NULL)
  })
}

#' Extract app_metadata from a FlightInfo object
#'
#' @param item A FlightInfo object
#' @return The app_metadata list or NULL if not present
#' @keywords internal
#' @noRd
.extract_app_metadata <- function(item, trace_state = NULL) {
  if (is.null(item)) return(NULL)

  meta <- item$app_metadata

  if (is.null(meta) || length(meta) == 0) return(NULL)

  meta_list <- tryCatch({
    meta_str <- reticulate::py_to_r(meta$decode("utf-8"))
    if (is.null(meta_str)) NULL else jsonlite::fromJSON(meta_str, simplifyDataFrame = FALSE)
  }, error = function(e) NULL)

  if (!is.list(meta_list)) return(NULL)

  if (is.list(meta_list) && !is.null(meta_list$trace_id)) {
    .record_trace_id(trace_state, meta_list$trace_id)
  }

  return(meta_list)
}

#' Attach frame property to a dataset object
#'
#' Helper function to attach a dataconnect_tbl frame to a dataset item.
#' Only attaches frame if the data contains a dataset_uuid (i.e., it's a dataset).
#'
#' @param data A dataset object with dataset_uuid, study_uuid, study_env_uuid, dataset_name
#' @param client A FlightClient object
#' @return The data object with $frame property attached if it's a dataset, otherwise returns data unchanged
#' @keywords internal
#' @noRd
.attach_dataset_frame <- function(data, client, trace_state = NULL) {
  # Only attach frame if this is a dataset (has dataset_uuid)
  if (is.null(data) || is.null(data$dataset_uuid)) {
    return(data)
  }
  
  base_params <- list(
    study_uuid = data$study_uuid,
    study_env_uuid = data$study_env_uuid,
    dataset_uuid = data$dataset_uuid,
    dataset_name = data$dataset_name
  )
  
  data$frame <- dataconnect_tbl(client, base_params, trace_state)
  return(data)
}

#' Process all flight info objects from an iterator
#'
#' @param py_iter A Python iterator of FlightInfo objects
#' @param client Optional FlightClient object to add frame property to datasets
#' @return A list of extracted data items
#' @keywords internal
#' @noRd
.process_iterator <- function(py_iter, client = NULL, trace_state = NULL) {
  results <- list()

  tryCatch({
    # Process each FlightInfo object
    reticulate::iterate(py_iter, function(item) {

      .extract_app_metadata(item, trace_state)

      data <- .extract_data(item)

      if (!is.null(data)) {
        
        # Add frame property if client is provided and this looks like a dataset
        if (!is.null(client) && !is.null(data$dataset_uuid)) {
          
          data <- .attach_dataset_frame(data, client, trace_state)
        }
        
        results <<- c(results, list(data))
      }
    })
  }, error = function(e) {
    parsed_error <- .parse_dataconnect_error(conditionMessage(e))
    .throw_dataconnect_error(parsed_error)
  })

  return(results)
}

#' Get all flights
#'
#' @param client A FlightClient object
#' @param criteria Base criteria for the query
#' @return A list of flights matching the criteria, with frame properties added for datasets
#' @keywords internal
#' @noRd
.get_flights <- function(client, criteria, trace_state = NULL) {

  all_results <- list()

  # Get iterator for flights
  py_iter <- .list_flights(client, criteria)

  # Process the iterator, passing client for frame creation
  processed <- .process_iterator(py_iter, client, trace_state)

  if (length(processed) > 0) {
    all_results <- c(all_results, processed)
  }

  return(all_results)
}

#' Retrieve data for a flight
#'
#' @param client A FlightClient object
#' @param ticket The ticket from a FlightInfo object
#' @param chunked Whether to read data in chunks (default: FALSE)
#' @param chunk_callback Optional callback function to process each chunk
#' @return An Arrow Table, or NULL if no data is returned
#' @keywords internal
#' @noRd
.get_data <- function(client, ticket, chunked = FALSE, chunk_callback = NULL, trace_state = NULL) {
  tryCatch({
    # Convert ticket to proper format if needed
    if(is.character(ticket)) {
      ticket <- reticulate::r_to_py(ticket)$encode("utf-8")
    } else if(is.list(ticket)) {
      json_str <- jsonlite::toJSON(ticket, auto_unbox = TRUE)
      pa_flight <- reticulate::import("pyarrow.flight")
      ticket <- pa_flight$Ticket(charToRaw(as.character(json_str)))
    }
    options <- .get_flight_options()
    # Get the reader
    reader <- client$do_get(ticket, options=options)
    trace_id <- tryCatch(
      .extract_schema_trace_id(reader$schema),
      error = function(e) NULL
    )
    .record_trace_id(trace_state, trace_id)

    if(chunked) {
      # Process in chunks
      py_chunks <- list()

      # Read chunks until StopIteration
      tryCatch({
        repeat {
          chunk <- reader$read_chunk()
          py_chunks[[length(py_chunks) + 1]] <- chunk$data
        }
      }, error = function(e) {
        # Just catch StopIteration and continue
        if(!grepl("StopIteration", e$message)) {
          stop(e)  # Re-throw other errors
        }
      })

      # Combine all chunks on the Python side, then convert to R
      if (length(py_chunks) > 0) {
        pa <- reticulate::import("pyarrow")
        combined_py_table <- pa$Table$from_batches(py_chunks)
        # Convert to R Arrow table
        result <- arrow::as_arrow_table(combined_py_table)
        
        # If callback is provided, call it with the result
        if(!is.null(chunk_callback)) {
          result <- chunk_callback(result)
        }
        
        return(result)
      }
      
      return(NULL)
    } else {
      # Read all data at once
      table <- reader$read_all()
      # Convert to R Arrow table
      if(requireNamespace("arrow", quietly = TRUE)) {
        result <- arrow::as_arrow_table(table)
        return(result)
      } else {
        # Try to convert to R object
        return(reticulate::py_to_r(table))
      }
    }
  }, error = function(e) {
    parsed_error <- .parse_dataconnect_error(conditionMessage(e))
    .throw_dataconnect_error(parsed_error)
  })
}

#' Get the catalog schema for a dataset via get_flight_info
#'
#' Retrieves the expected column types from the data catalog by calling
#' get_flight_info on the Arrow Flight Server. The catalog schema represents
#' the intended data types (e.g., Integer) which may differ from how Snowflake
#' stores and returns them (e.g., as Double/float64).
#'
#' @param client A FlightClient object
#' @param ticket_data A list containing the ticket data (dataset identifiers)
#' @return An Arrow Schema from the data catalog, or NULL if unavailable
#' @keywords internal
#' @noRd
.get_catalog_schema <- function(client, ticket_data) {
  tryCatch({
    pa_flight <- reticulate::import("pyarrow.flight")

    # Build a FlightDescriptor from ticket_data (same format as ticket)
    json_str <- jsonlite::toJSON(ticket_data, auto_unbox = TRUE)
    descriptor <- pa_flight$FlightDescriptor$for_command(charToRaw(as.character(json_str)))

    options <- .get_flight_options()

    # Get flight info which contains the catalog schema
    flight_info <- client$get_flight_info(descriptor, options = options)

    # Extract and return the schema
    if (!is.null(flight_info) && !is.null(flight_info$schema)) {
      return(arrow::as_schema(flight_info$schema))
    }

    return(NULL)
  }, error = function(e) {
    # If get_flight_info fails, return NULL and proceed without type casting
    return(NULL)
  })
}

#' Cast double columns to integer based on catalog schema
#'
#' Compares the fetched data schema with the catalog schema and casts
#' columns that are float64/double in the data but integer (int32/int64)
#' in the catalog to their correct integer types.
#'
#' @param table An Arrow Table with the fetched data
#' @param catalog_schema An Arrow Schema representing the expected catalog types
#' @return An Arrow Table with corrected column types
#' @keywords internal
#' @noRd
.cast_to_catalog_types <- function(table, catalog_schema) {
  if (is.null(table) || is.null(catalog_schema)) {
    return(table)
  }

  data_col_names <- names(table)

  for (i in seq_len(catalog_schema$num_fields)) {
    catalog_field <- catalog_schema$field(i - 1L)
    col_name <- catalog_field$name

    # Check if this column exists in the data
    if (!(col_name %in% data_col_names)) next

    data_type_str <- table[[col_name]]$type$ToString()
    catalog_type_str <- catalog_field$type$ToString()

    # Cast double/float64 columns to integer types if catalog says integer
    if (data_type_str == "double" && catalog_type_str %in% c("int32", "int64")) {
      target_type <- if (catalog_type_str == "int32") arrow::int32() else arrow::int64()
      table[[col_name]] <- tryCatch(
        table[[col_name]]$cast(target_type),
        error = function(e) table[[col_name]]
      )
    }
  }

  return(table)
}

#' Mark timezone-naive timestamp columns as UTC
#'
#' The server sends timestamps without a timezone. R arrow converts those to
#' POSIXct without a tzone, which R prints in the session's local timezone,
#' shifting the displayed values. Tagging them as UTC is metadata-only and
#' makes R show the same wall-clock values as the Python SDK and the UI.
#'
#' @param table An Arrow Table
#' @return An Arrow Table with naive timestamp columns typed as timestamp[unit, tz=UTC]
#' @keywords internal
#' @noRd
.naive_timestamps_to_utc <- function(table) {
  if (is.null(table)) {
    return(table)
  }

  # Use SetColumn by position: arrow's `[[<-` resolves by name, which breaks on duplicate column names
  fields <- table$schema$fields
  for (i in seq_along(fields)) {
    field <- fields[[i]]
    field_type <- field$type
    if (inherits(field_type, "Timestamp") && !nzchar(field_type$timezone())) {
      utc_type <- arrow::timestamp(field_type$unit(), timezone = "UTC")
      table <- table$SetColumn(
        i - 1L,
        arrow::field(field$name, utc_type, nullable = field$nullable),
        table$column(i - 1L)$cast(utc_type)
      )
    }
  }

  return(table)
}

#' Get raw dataset data (internal function)
#'
#' @param client A FlightClient object
#' @param ticket_data A list containing the ticket data
#' @param chunked Whether to read data in chunks (default: FALSE)
#' @param chunk_callback Optional callback function to process each chunk
#' @return An Arrow Table with the raw dataset data, or NULL if no data is returned
#' @keywords internal
#' @noRd
.get_dataset_raw <- function(client, ticket_data, chunked = FALSE, chunk_callback = NULL, trace_state = NULL) {
  if(is.null(ticket_data) || length(ticket_data) < 1) {
    stop("Ticket must be provided")
  }

  pa_flight <- reticulate::import("pyarrow.flight")

  # Convert to JSON string
  json_str <- jsonlite::toJSON(ticket_data, auto_unbox = TRUE)

  # Create a Flight Ticket object from the encoded JSON string
  ticket <- pa_flight$Ticket(charToRaw(as.character(json_str)))

  # Get the catalog schema to determine expected column types
  catalog_schema <- .get_catalog_schema(client, ticket_data)

  # Get the data
  result <- .get_data(client, ticket, chunked = chunked, chunk_callback = chunk_callback, trace_state = trace_state)

  # Apply catalog type corrections (e.g., cast double to integer where catalog expects integer)
  if (!is.null(result) && !is.null(catalog_schema)) {
    result <- .cast_to_catalog_types(result, catalog_schema)
  }

  result <- .naive_timestamps_to_utc(result)

  return(result)
}

#' Get a specific dataset
#'
#' @param client A FlightClient object
#' @param dataset_uuid UUID of the dataset
#' @return A dataset object with metadata and frame property
#' @keywords internal
#' @noRd
.get_dataset <- function(client, dataset_uuid, trace_state = NULL) {

  # Build ticket_data from provided identifiers
  ticket_data <- list(
    dataset_uuid = dataset_uuid,
    dataset_name = ""
  )
  
  # Build dataset object with metadata
  dataset_obj <- list(
    dataset_uuid = dataset_uuid
  )
  
  # Attach a lazy frame for data retrieval
  dataset_obj$frame <- if (is.null(trace_state)) {
    dataconnect_tbl(client, ticket_data)
  } else {
    dataconnect_tbl(client, ticket_data, trace_state)
  }
  
  return(dataset_obj)
}

#' List studies from a Flight server
#' @param client A FlightClient object
#' @param search_study_name full or part of the study name to search by
#' @return A named list with `total_records` and `studies`
#' @keywords internal
#' @noRd
.get_studies <- function(
  client,
  search_study_name = "",
  trace_state = NULL
) {
  criteria <- list(
    flight_type = "STUDIES",
    search_study_name = search_study_name
  )

  py_iter <- .list_flights(client, criteria)
  studies <- list()
  total_records <- 0L
  is_first_item <- TRUE

  tryCatch({
    reticulate::iterate(py_iter, function(item) {

      .extract_app_metadata(item, trace_state)

      if (is_first_item) {
        if (!is.null(item$total_records)) {
          total_records <<- as.integer(item$total_records)
        }

        is_first_item <<- FALSE
      }

      data <- .extract_data(item, simplify_data_frame = FALSE)

      if (!is.null(data) && !is.null(data$environments) && is.list(data$environments)) {
        make_study_environment <- function(env) {
          if (is.null(env) || !is.list(env)) {
            return(NULL)
          }

          return(StudyEnvironment$new(
            uuid = env$uuid,
            name = env$name,
            oid = env$oid,
            blinding_required = env$blinding_required
          ))
        }

        data$environments <- Filter(
          Negate(is.null),
          lapply(data$environments, make_study_environment)
        )
      }

      if (!is.null(data)) {
        studies[[length(studies) + 1]] <<- data
      }
    })
  }, error = function(e) {
    parsed_error <- .parse_dataconnect_error(conditionMessage(e))
    .throw_dataconnect_error(parsed_error)
  })

  return(list(
    total_records = total_records,
    studies = studies
  ))
}

#' List datasets from a Flight server
#'
#' @param client A FlightClient object
#' @param study_environment_uuid UUID of the study environment to filter by
#' @param search_dataset_name full or part of the dataset name to search by
#' @param page Page number for paginated results
#' @param page_size Number of results per page
#' @return A named list with `total_records`, `pagination`, and `datasets`
#' @keywords internal
#' @noRd
.get_datasets <- function(
  client,
  study_environment_uuid,
  search_dataset_name,
  page,
  page_size,
  trace_state = NULL
) {
  criteria <- list(
    flight_type = "DATASETS",
    study_environment_uuid = study_environment_uuid,
    search_dataset_name = search_dataset_name,
    page = page,
    page_size = page_size
  )

  py_iter <- .list_flights(client, criteria)

  first_item <- TRUE
  total_records <- 0L
  datasets <- list()
  pagination <- list(
    page = page,
    page_size = page_size,
    total_pages = 0L
  )

  tryCatch({
    reticulate::iterate(py_iter, function(item) {
      if (first_item) {
        app_metadata <- .extract_app_metadata(item, trace_state)

        if (!is.null(app_metadata) && !is.null(app_metadata$pagination)) {

          if (!is.null(app_metadata$pagination$total_pages)) {
            pagination$total_pages <<- as.integer(app_metadata$pagination$total_pages)
          }

          if (!is.null(app_metadata$pagination$page)) {
            pagination$page <<- as.integer(app_metadata$pagination$page)
          }

          if (!is.null(app_metadata$pagination$page_size)) {
            pagination$page_size <<- as.integer(app_metadata$pagination$page_size)
          }
        }

        if (!is.null(item$total_records)) {
          total_records <<- as.integer(item$total_records)
        }

        first_item <<- FALSE
      }

      data <- .extract_data(item)

      if (!is.null(data)) {
        data <- .attach_dataset_frame(data, client, trace_state)
        datasets[[length(datasets) + 1]] <<- data
      }

    })
  }, error = function(e) {
    parsed_error <- .parse_dataconnect_error(conditionMessage(e))
    .throw_dataconnect_error(parsed_error)
  })

  return(list(
    total_records = total_records,
    pagination = pagination,
    datasets = datasets
  ))
}

#' List versions of a dataset from a Flight server
#'
#' @param client A FlightClient object
#' @param dataset_uuid UUID of the dataset to filter by
#' @return A list of dataset version records
#' @keywords internal
#' @noRd
.get_dataset_versions <- function(client, dataset_uuid, trace_state = NULL) {

  criteria <- list(
    flight_type = "VERSIONS",
    dataset_uuid = dataset_uuid
  )

  # need not set page_size as Arrow Flight Server does not support pagination
  return(.get_flights(client, criteria, trace_state))
}
