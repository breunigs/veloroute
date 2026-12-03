defmodule Util.Download do
  require Benchmark

  @spec to_file(binary(), binary(), non_neg_integer()) :: :ok | {:error, atom | binary()}
  @doc """
  Downloads from the URL to the given path. The target path's partent
  directories must be present, but the file itself may not.
  """
  def to_file(url, file, allowed_redirects \\ 3) do
    Benchmark.measure("downloading #{file}", fn ->
      to_file_raw(url, file, allowed_redirects)
    end)
  end

  # some servers (e.g. geofabrik) stall or send redirect loops to clients that
  # do not identify themselves
  defp request_headers,
    do: [{"user-agent", "#{Settings.r(:email)} -- basemap/asset downloader"}]

  defp to_file_raw(url, file, allowed_redirects) do
    case fetch(url, file) do
      {:redirect, location} when allowed_redirects > 0 ->
        url
        |> URI.merge(location)
        |> URI.to_string()
        |> to_file_raw(file, allowed_redirects - 1)

      {:redirect, _location} ->
        {:error, "too many redirects"}

      result ->
        result
    end
  end

  # hackney buffers the whole body in memory for request/5, which fails for
  # files larger than its max_body_size. So drive the connection ourselves and
  # stream the body to disk.
  defp fetch(url, file) do
    with {:ok, conn} <-
           :hackney.connect(url,
             pool: false,
             recv_timeout: :infinity,
             connect_timeout: 30_000
           ) do
      try do
        with {:ok, code, headers, _conn} <-
               :hackney.send_request(conn, {:get, request_path(url), request_headers(), ""}) do
          case code do
            200 ->
              to_tmp_file(conn, file)

            redirect when redirect in [301, 302, 303, 307, 308] ->
              {:redirect, get_location(headers)}

            code ->
              {:error, "unexpected status code: #{code}\nheaders: #{inspect(headers)}"}
          end
        end
      after
        :hackney.close(conn)
      end
    end
  end

  defp to_tmp_file(conn, file) do
    tmp = "#{file}.#{System.unique_integer([:positive])}.tmp"

    try do
      with {:ok, handle} <- File.open(tmp, [:write, :binary, :exclusive, :delayed_write]),
           :ok <- write_body(conn, handle),
           :ok <- File.close(handle) do
        File.rename(tmp, file)
      end
    after
      File.rm(tmp)
    end
  end

  defp request_path(url) do
    uri = URI.parse(url)
    path = uri.path || "/"
    if uri.query, do: "#{path}?#{uri.query}", else: path
  end

  defp get_location(headers) do
    {_, location} = List.keyfind(headers, "Location", 0) || List.keyfind(headers, "location", 0)
    location
  end

  defp write_body(conn, handle) do
    case :hackney.stream_body(conn) do
      {:ok, data} ->
        IO.binwrite(handle, data)
        write_body(conn, handle)

      :done ->
        :ok

      {:error, reason} ->
        {:error, "hackney stream_body failed: #{inspect(reason)}"}
    end
  end
end
