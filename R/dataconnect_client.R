# DataConnect Client using Reference Classes (consistent with DataConnectRef pattern)

#' DataConnect Client Reference Class
#'
#' A reference class for interacting with the DataConnect service. This client provides
#' methods for connecting to DataConnect servers, retrieving study environments, 
#' datasets, their versions, fetching data, performing dry runs for publishing,
#' and publishing data.
#'
#' @section Fields:
#' \describe{
#'   \item{.client}{Internal client connection object}
#'   \item{.ns}{Package namespace reference for consistent function access}
#'   \item{trace_id}{Trace ID from the most recent request (the last page for paginated iteration)page for paginated iteration), or NULL}
#' }
#'
#' @section Methods:
#' \describe{
#'  \item{\code{studies(search_study_name)}}{
#'     Retrieve all available studies.
#'     \itemize{
#'       \item \code{search_study_name}: Filter for study names (optional, default: "")
#'     }
#'     Returns a list with \code{total_records} (integer) and \code{studies} array.
#'     Each study has \code{name}, \code{uuid}, and \code{environments} array.
#'     Each environment has \code{name}, \code{uuid}, \code{oid}, and
#'     \code{blinding_required} (\code{oid} is \code{""} when not provided by the
#'     server; \code{blinding_required} is \code{TRUE}/\code{FALSE} when provided,
#'     or \code{NULL} when missing or null).
#'   }
#'   \item{\code{datasets(study_environment_uuid, search_dataset_name, page, page_size)}}{
#'     Get all datasets for a specific study environment.
#'     \itemize{
#'       \item \code{study_environment_uuid}: UUID of the target study environment (required)
#'       \item \code{search_dataset_name}: Optional dataset name filter (default: "")
#'       \item \code{page}: Page number for paginated results (optional, default: 1)
#'       \item \code{page_size}: Number of results per page (optional, default: 50)
#'     }
#'     Returns a list with \code{total_records} (integer), \code{pagination} (list),
#'     and \code{datasets} (list).
#'
#'     Note: as of v1.3.0 the deprecated \code{study_uuid} parameter has been removed.
#'   }
#'   \item{\code{dataset_versions(dataset_uuid)}}{
#'     Retrieve all versions of a specific dataset.
#'     \itemize{
#'       \item \code{dataset_uuid}: UUID of the target dataset (required)
#'     }
#'     Returns a list of version records.
#'
#'     Note: as of v1.3.0 the deprecated \code{study_uuid} and \code{study_environment_uuid}
#'     parameters have been removed.
#'   }
#'   \item{\code{fetch_data(dataset_uuid)}}{
#'     Retrieve data from a single dataset.
#'     \itemize{
#'       \item \code{dataset_uuid}: UUID of the target dataset (required)
#'     }
#'     Returns the actual dataset data.
#'
#'     Note: as of v1.3.0 the deprecated \code{study_uuid} and \code{study_environment_uuid}
#'     parameters have been removed.
#'   }
#'   \item{\code{dry_publish(project_token, dataset_name, key_columns, source_datasets, data, datetime_formats = NULL)}}{
#'     Validate publishing parameters without actually publishing data to DataConnect.
#'     This method performs validation checks and returns feedback without making changes.
#'     \itemize{
#'       \item \code{project_token}: Authentication token for the target project (required)
#'       \item \code{dataset_name}: Name for the dataset to be published (required)
#'       \item \code{key_columns}: List of key column names (required)
#'       \item \code{source_datasets}: List of source dataset references (required)
#'       \item \code{data}: The data to be validated for publishing (required)
#'       \item \code{datetime_formats}: The datetime formats to be validated for publishing (optional)
#'     }
#'     Returns validation results and any potential issues.
#'   }
#'   \item{\code{publish(project_token, dataset_name, key_columns, source_datasets, data, datetime_formats = NULL)}}{
#'     Publish a dataset to DataConnect service.
#'     \itemize{
#'       \item \code{project_token}: Authentication token for the target project (required)
#'       \item \code{dataset_name}: Name for the dataset to be published (required)
#'       \item \code{key_columns}: List of key column names (required)
#'       \item \code{source_datasets}: List of source dataset references (required)
#'       \item \code{data}: The data to be published (required, cannot be null)
#'       \item \code{datetime_formats}: The datetime formats to be applied for publishing (optional)
#'     }
#'     Returns the result of the publishing operation.
#'   }
#'   \item{\code{get_datetime_formats(project_token, type = "all")}}{
#'     Retrieve supported date and datetime format strings for publish validation.
#'     \itemize{
#'       \item \code{project_token}: Authentication token for the target project (required)
#'       \item \code{type}: Optional filter. Accepted values: \code{"all"}, \code{"date"}, \code{"datetime"}
#'     }
#'     Returns a data.frame with columns \code{index}, \code{format}, and \code{type}.
#'   }
#' }
#'
#' @examples
#' \dontrun{
#' # Initialize and create a new connection
#' client <- init(token = "authentication_token_here")
#'
#' # Get studies
#' studies <- client$studies(
#'   search_study_name = "my_study_name"
#' )
#'
#' # Get datasets for a study environment
#' datasets <- client$datasets(study_environment_uuid = env_uuid, search_dataset_name = "my_dataset", page = 3, page_size = 10)
#'
#' # Get dataset versions for a specific dataset
#' versions <- client$dataset_versions(dataset_uuid = dataset_uuid)
#'
#' # Fetch data of a specific dataset
#' data <- client$fetch_data(dataset_uuid = dataset_uuid)
#' 
#' # Dry run publishing validation
#' validation <- client$dry_publish(
#'   project_token = "token",
#'   dataset_name = "my_dataset",
#'   key_columns = c("id"),
#'   source_datasets = list(),
#'   data = my_data,
#'   datetime_formats = list()
#' )
#' 
#' # Publish dataset
#' result <- client$publish(
#'   project_token = "token",
#'   dataset_name = "my_dataset",
#'   key_columns = c("id"),
#'   source_datasets = list(),
#'   data = my_data,
#'   datetime_formats = list()
#' )
#'
#' # Get supported datetime formats
#' datetime_formats <- client$get_datetime_formats(
#'   project_token = "token",
#'   type = "all"
#' )
#' }
#' 
#' @export
#' @exportClass DataConnectClient
DataConnectClient <- setRefClass(
  "DataConnectClient",
  fields = list(
    .client = "ANY",
    .ns = "ANY",
    .trace_state = "ANY"
  ),
  methods = list(

    initialize = function(url = "host.docker.internal", port = 5005, use_tls = FALSE, token = "", permanent = FALSE) {
      "Initialize DataConnect client with server connection"

      # Store package namespace for consistent function access
      .self$.ns <- asNamespace("dataconnect")

      # Authentication is handled via DATACONNECT_TOKEN environment variable
      .self$.ns$.set_dataconnect_token(token, permanent)

      # Create internal client using existing connect function
      connection <- .connect(url, port, use_tls)
      .self$.client <- connection$client
      .self$.trace_state <- connection$trace_state

      makeActiveBinding("trace_id", function(value) {
        if (!missing(value)) {
          stop("trace_id is read-only")
        }
        .self$.trace_state$trace_id
      }, .self)
    },

    studies = function(
      search_study_name = "",
      page = NULL,
      page_size = NULL
    ) {
      "Get all studies"

      if (!is.null(page) || !is.null(page_size)) {
        warning("'page' and 'page_size' parameters are deprecated and have no effect. studies() now returns all results in a single response.")
      }

      studies_spec <- .self$.ns$.with_trace_id(
        .self,
        .get_studies(.self$.client, search_study_name, .self$.trace_state)
      )

      return(studies_spec)
    },

    datasets = function(study_environment_uuid, search_dataset_name = "", page = 1, page_size = 50) {
      "Get all datasets for a study environment"

      return(.self$.ns$.with_trace_id(
        .self,
        .get_datasets(
          client = .self$.client,
          study_environment_uuid = study_environment_uuid,
          search_dataset_name = search_dataset_name,
          page = page,
          page_size = page_size,
          trace_state = .self$.trace_state
        )
      ))
    },

    dataset_versions = function (dataset_uuid) {
      "Get versions of a dataset"

      return(.self$.ns$.with_trace_id(
        .self,
        .get_dataset_versions(client = .self$.client, dataset_uuid = dataset_uuid, trace_state = .self$.trace_state)
      ))
    },

    fetch_data = function(dataset_uuid) {
      "Fetch data of a dataset"

      # Use existing function to get single dataset
      return(.self$.ns$.with_trace_id(
        .self,
        .get_dataset(
          client = .self$.client,
          dataset_uuid = dataset_uuid,
          trace_state = .self$.trace_state
        )
      ))
    },

    dry_publish = function(project_token, dataset_name, key_columns, source_datasets, data, datetime_formats = NULL) {
      config <- list(
        project_token = project_token,
        dataset_name = dataset_name,
        dataset_description = dataset_name, # This will be removed in future versions
        key_columns = key_columns,
        source_datasets = source_datasets,
        datetime_formats = datetime_formats,
        is_dry_publish = TRUE # Note: This flag is for internal use in the publish function to determine if it's a dry run or actual publish
      )

      # Use normalized namespace access
      return(.self$.ns$.with_trace_id(
        .self,
        .self$.ns$.publish(.self$.client, config, data, trace_state = .self$.trace_state)
      ))
    },

    publish = function(project_token, dataset_name, key_columns, source_datasets, data, datetime_formats = NULL) {
      config <- list(
        project_token = project_token,
        dataset_name = dataset_name,
        dataset_description = dataset_name, # This will be removed in future versions
        key_columns = key_columns,
        source_datasets = source_datasets,
        datetime_formats = datetime_formats,
        is_dry_publish = FALSE # Note: This flag is for internal use in the publish function to determine if it's a dry run or actual publish
      )

      # Use normalized namespace access
      return(.self$.ns$.with_trace_id(
        .self,
        .self$.ns$.publish(.self$.client, config, data, trace_state = .self$.trace_state)
      ))
    },

    get_datetime_formats = function(project_token, type = "all") {
      return(.self$.ns$.with_trace_id(
        .self,
        .self$.ns$.get_datetime_formats(.self$.client, project_token, type, trace_state = .self$.trace_state)
      ))
    }
  )
)

#' Initialize DataConnect client
#'
#' Creates and returns a new DataConnectClient object for interacting with a DataConnect server.
#'
#' @param url Character. Server URL. Default is "enodia-gateway-sandbox.platform.imedidata.net".
#' @param port Integer. Server port. Default is 443.
#' @param use_tls Logical. Whether to use TLS for the connection. Default is TRUE.
#' @param token Character. User authentication token generated from the Developer Center in Medidata Data Connect.
#'
#' @return A DataConnectClient object.
#'
#' @examples
#' \dontrun{
#' client <- init(token = "authentication_token_here")
#' }
#'
#' @export
init <- function(url = "enodia-gateway.platform.imedidata.com", port = 443, use_tls = TRUE, token) {
  DataConnectClient$new(url = url, port = port, use_tls = use_tls, token = token)
}
