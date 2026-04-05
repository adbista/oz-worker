%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Compute-and-cache layer for the Schema.org JSON-LD manifest stored
%%% in each od_handle document.
%%%
%%% The manifest is the pre-rendered JSON binary that gets embedded in
%%% the share landing page as {@lt;script type="application/ld+json"@gt;}.
%%% It is computed from the raw XML metadata through the full pipeline:
%%%
%%%   raw XML -> oai_xml:parse -> imo_parser:parse -> enrich ->
%%%             imo_to_manifest_jsonld:convert -> JSON binary
%%%
%%% A version tag (see imo_to_manifest_jsonld:version/0) is stored
%%% alongside the cached manifest. On read, if the stored version does
%%% not match the current pipeline version, the cache is considered
%%% stale and the manifest is recomputed transparently.
%%%
%%% Entry points:
%%%   generate/1       - (re)computes and persists the manifest; called
%%%                      from handle_logic_plugin on metadata create/update.
%%%   get_or_generate/1 - returns the cached manifest if fresh, otherwise
%%%                       recomputes, persists, and returns; called from
%%%                       handle_web_discovery on every landing-page GET.
%%% @end
%%%-------------------------------------------------------------------
-module(handle_manifest_jsonld).
-author("Adam Bista").

-include("datastore/oz_datastore_models.hrl").
-include("metadata/imo.hrl").
-include_lib("ctool/include/logging.hrl").

-export([generate/1, get_or_generate/1]).

%%%===================================================================
%%% API
%%%===================================================================

%%--------------------------------------------------------------------
%% @doc
%% Forces (re)computation of the Schema.org JSON-LD manifest from the
%% raw metadata and persists both manifest and IMO into the document.
%%
%% Called from handle_logic_plugin after metadata create/update.
%% @end
%%--------------------------------------------------------------------
-spec generate(od_handle:id()) -> ok.
generate(HandleId) ->
    case od_handle:get(HandleId) of
        {ok, #document{value = Handle}} ->
            recompute_and_persist(HandleId, Handle),
            ok;
        {error, _Reason} ->
            ok
    end.


%%--------------------------------------------------------------------
%% @doc
%% Returns the cached manifest JSON-LD binary if the stored pipeline
%% version matches the current one. Otherwise recomputes, persists,
%% and returns the fresh manifest.
%%
%% Returns `undefined` when the handle cannot be read at all.
%% @end
%%--------------------------------------------------------------------
-spec get_or_generate(od_handle:id()) -> binary() | undefined.
get_or_generate(HandleId) ->
    case od_handle:get(HandleId) of
        {ok, #document{value = Handle}} ->
            CurrentVersion = imo_to_manifest_jsonld:version(),
            case Handle of
                #od_handle{manifest_jsonld = Cached, manifest_jsonld_version = V}
                  when Cached =/= undefined, V =:= CurrentVersion ->
                    Cached;
                _ ->
                    recompute_and_persist(HandleId, Handle)
            end;
        {error, _Reason} ->
            undefined
    end.


%%%===================================================================
%%% Internal functions
%%%===================================================================

%% @private
%% @doc Recomputes the manifest from the handle's raw metadata,
%% persists the result, and returns the JSON-LD binary.
-spec recompute_and_persist(od_handle:id(), od_handle:record()) -> binary().
recompute_and_persist(HandleId, Handle) ->
    {ManifestJsonLd, ImoRecordBin} = compute_manifest_and_imo(Handle),
    Version = imo_to_manifest_jsonld:version(),
    {ok, _} = od_handle:update(HandleId, fun(H) ->
        {ok, H#od_handle{
            manifest_jsonld = ManifestJsonLd,
            manifest_jsonld_version = Version,
            imo = ImoRecordBin
        }}
    end),
    ManifestJsonLd.

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Runs the full metadata pipeline on the od_handle record:
%% parse raw XML -> build IMO -> enrich with defaults -> convert to
%% Schema.org JSON-LD map -> encode as pretty-printed JSON binary.
%%
%% All URLs (landing page, content-manifest) are resolved at cache-write
%% time using the canonical Onezone domain, so the stored manifest
%% requires no patching at serve time.
%% @end
%%--------------------------------------------------------------------
-spec compute_manifest_and_imo(od_handle:record()) -> {binary(), binary()}.
compute_manifest_and_imo(#od_handle{
    resource_id = ShareId,
    public_handle = PublicHandle,
    metadata = RawMetadata,
    metadata_schema = MetadataSchema,
    creation_time = CreationTime
}) ->
    Imo0 = parse_imo(MetadataSchema, RawMetadata),
    Imo = enrich_imo_with_defaults(Imo0, CreationTime),
    LandingPageUrl = od_share:build_public_url(ShareId),
    ContentManifestJsonLdUrl = handle_signposting:build_content_manifest_jsonld_redirect_url(ShareId),
    JsonLdMap = imo_to_manifest_jsonld:convert(Imo, LandingPageUrl, PublicHandle, ContentManifestJsonLdUrl),
    ManifestJsonLd = json_utils:encode(JsonLdMap, [pretty]),
    ImoRecordBin = imo_record_codec:encode(Imo),
    {ManifestJsonLd, ImoRecordBin}.


%% @private
-spec parse_imo(od_handle:metadata_schema(), od_handle:raw_metadata()) ->
    #imo_record{}.
parse_imo(MetadataSchema, RawMetadata) ->
    case oai_xml:parse(RawMetadata) of
        {ok, ParsedXml} ->
            case imo_parser:parse(MetadataSchema, ParsedXml) of
                {ok, Imo} ->
                    Imo;
                {error, _Reason} ->
                    #imo_record{source_schema = dc}
            end;
        error ->
            #imo_record{source_schema = dc}
    end.


%% @private
%% @doc Enriches the IMO with fallback values from the handle record.
%% Falls back to "Anonymous" when no creator is present, and to the
%% handle's creation_time when no date is available. Ensures "Dataset"
%% keyword is always present.
-spec enrich_imo_with_defaults(#imo_record{}, non_neg_integer()) ->
    #imo_record{}.
enrich_imo_with_defaults(Imo, CreationTime) ->
    Imo1 = maybe_add_fallback_creator(Imo),
    Imo2 = maybe_add_fallback_date(Imo1, CreationTime),
    ensure_dataset_keyword(Imo2).


%% @private
-spec maybe_add_fallback_creator(#imo_record{}) -> #imo_record{}.
maybe_add_fallback_creator(#imo_record{creators = [_ | _]} = Imo) ->
    Imo;
maybe_add_fallback_creator(Imo) ->
    Imo#imo_record{creators = [#imo_agent{name = <<"Anonymous">>}]}.


%% @private
-spec maybe_add_fallback_date(#imo_record{}, non_neg_integer()) -> #imo_record{}.
maybe_add_fallback_date(#imo_record{dates = [_ | _]} = Imo, _) ->
    Imo;
maybe_add_fallback_date(#imo_record{publication_year = PY} = Imo, _) when PY =/= undefined ->
    Imo;
maybe_add_fallback_date(Imo, CreationTime) when is_integer(CreationTime), CreationTime > 0 ->
    {{Y, M, D}, _} = calendar:gregorian_seconds_to_datetime(
        CreationTime + 62167219200  %% POSIX epoch -> Gregorian seconds
    ),
    DateBin = iolist_to_binary(io_lib:format("~4..0B-~2..0B-~2..0B", [Y, M, D])),
    Imo#imo_record{dates = [#imo_date{value = DateBin, date_type = <<"Issued">>}]};
maybe_add_fallback_date(Imo, _) ->
    Imo.


%% @private
-spec ensure_dataset_keyword(#imo_record{}) -> #imo_record{}.
ensure_dataset_keyword(#imo_record{subjects = Subjects} = Imo) ->
    HasDataset = lists:any(fun(#imo_subject{value = V}) ->
        string:lowercase(binary_to_list(V)) =:= "dataset"
    end, Subjects),
    case HasDataset of
        true -> Imo;
        false -> Imo#imo_record{subjects = [#imo_subject{value = <<"Dataset">>} | Subjects]}
    end.
