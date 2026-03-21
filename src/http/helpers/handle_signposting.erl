%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Implements FAIR Signposting for Onezone public share landing pages.
%%%
%%% Endpoints:
%%%   /share/:id               - landing page (HTTP 200 with Link header pointing to linkset)
%%%   /share/:id/linkset       - linkset document (cite-as, type, describedby)
%%%   /share/:id/metadata/:fmt - raw metadata XML
%%% @end
%%% https://signposting.org/FAIR/apples-hackathon/FAIR-signposting-links.png - diagram with 
%%% different anchors related to the same landing page - reason for linkset grouping logic
%%%-------------------------------------------------------------------
-module(handle_signposting).
-author("Adam Bista").

-include("datastore/oz_datastore_models.hrl").
-include("http/gui_paths.hrl").
-include_lib("ctool/include/logging.hrl").


-export([
    build_linkset_link_header/2,
    build_linkset_url/2,
    build_linkset_json/3,
    build_landing_url/2,
    build_cite_as_data/1,
    build_signposting_data/3
]).

%%%===================================================================
%%% API
%%%===================================================================

%%--------------------------------------------------------------------
%% @doc
%% Builds the HTTP "Link" header map pointing to the linkset document.
%% Suitable for merging directly into a Cowboy response headers map.
%% Used by landing page, metadata, and JSON-LD endpoints.
%% @end
%%--------------------------------------------------------------------
-spec build_linkset_link_header(od_share:id(), cowboy_req:req()) ->
    #{binary() => binary()}.
build_linkset_link_header(ShareId, Req) ->
    LinksetUrl = build_linkset_url(ShareId, Req),
    #{<<"link">> => <<"<", LinksetUrl/binary, ">; rel=\"linkset\"; type=\"application/linkset+json\"">>}.

%%--------------------------------------------------------------------
%% @doc
%% Builds the absolute URL of the linkset endpoint.
%% @end
%%--------------------------------------------------------------------
-spec build_linkset_url(od_share:id(), cowboy_req:req()) -> binary().
build_linkset_url(ShareId, Req) ->
    BaseUrl = build_base_url(Req),
    <<BaseUrl/binary, "/share/", ShareId/binary, "/linkset">>.

%%--------------------------------------------------------------------
%% @doc
%% Builds the linkset JSON document for a share.
%% Produces multiple anchor objects:
%%   1. Landing page anchor with all forward relations
%%      (cite-as, type, describedby, item).
%%   2. One anchor per metadata URL with rel="describes" pointing back
%%      to the landing page (FAIR Signposting Level 2 bidirectionality).
%%   3. One anchor per content item with rel="collection" pointing back
%%      to the landing page.
%% @end
%%--------------------------------------------------------------------
-spec build_linkset_json(od_share:id(), map(), cowboy_req:req()) -> binary().
build_linkset_json(ShareId, ShareData, Req) ->
    LandingUrl = build_landing_url(ShareId, Req),
    SignData   = build_signposting_data(ShareId, ShareData, Req),
    Grouped = lists:foldl(fun(Tuple, Acc) ->
        {Rel, Entry} = signposting_tuple_to_linkset_entry(Tuple),
        maps:update_with(Rel, fun(L) -> L ++ [Entry] end, [Entry], Acc)
    end, #{}, SignData),
    LandingObj  = maps:merge(#{<<"anchor">> => LandingUrl}, Grouped),
    ReverseObjs = build_reverse_anchor_objects(LandingUrl, SignData),
    json_utils:encode(#{<<"linkset">> => [LandingObj | ReverseObjs]}).

%%--------------------------------------------------------------------
%% @doc
%% Builds the absolute URL of the canonical landing page.
%% @end
%%--------------------------------------------------------------------
-spec build_landing_url(od_share:id(), cowboy_req:req()) -> binary().
build_landing_url(ShareId, Req) ->
    BaseUrl = build_base_url(Req),
    <<BaseUrl/binary, "/share/", ShareId/binary>>.

%%--------------------------------------------------------------------
%% @doc
%% Builds signposting data as a flat list of {Rel, Href[, Type[, Profile]]} tuples.
%% @end
%%--------------------------------------------------------------------
-spec build_signposting_data(od_share:id(), map(), cowboy_req:req()) ->
    [{binary(), binary()} |
     {binary(), binary(), binary()} |
     {binary(), binary(), binary(), binary() | undefined}].
build_signposting_data(ShareId, ShareData, Req) ->
    lists:flatten([
        build_cite_as_data(ShareData),
        build_type_data(),
        build_item_data(ShareId, Req),
        build_describedby(ShareId, ShareData, Req)
    ]).



%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds supplementary anchor objects for the linkset.
%%
%% For each describedby URL (metadata resources and JSON-LD manifest):
%%   anchor = MetadataUrl, rel="describes" -> LandingUrl
%%
%% For each item URL (content download):
%%   anchor = ContentUrl, rel="collection" -> LandingUrl
%%
%% This satisfies FAIR Signposting Level 2 requirements for bidirectional
%% navigation: harvesters following a describedby link can confirm what
%% resource the metadata describes, and harvesters following an item link
%% can navigate back to the landing page.
%% @end
%%--------------------------------------------------------------------
-spec build_reverse_anchor_objects(binary(), list()) -> [map()].
build_reverse_anchor_objects(LandingUrl, SignData) ->
    DescribedByUrls = [Href || {<<"describedby">>, Href, _}    <- SignData]
                   ++ [Href || {<<"describedby">>, Href, _, _} <- SignData],
    ItemUrls        = [Href || {<<"item">>,        Href, _}    <- SignData],
    LandingRef      = [#{<<"href">> => LandingUrl}],
    DescObjs = [#{<<"anchor">> => Url, <<"describes">>  => LandingRef} || Url <- DescribedByUrls],
    CollObjs = [#{<<"anchor">> => Url, <<"collection">> => LandingRef} || Url <- ItemUrls],
    DescObjs ++ CollObjs.

%%%===================================================================
%%% Internal link builders
%%%===================================================================

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds cite-as link data pointing to the persistent identifier.
%% @end
%%--------------------------------------------------------------------
-spec build_cite_as_data(map()) -> [{binary(), binary()}].
build_cite_as_data(ShareData) ->
    case maps:get(<<"handleId">>, ShareData, undefined) of
        undefined ->
            [];
        HandleId ->
            case handle_logic:get_public_data(?ROOT, HandleId) of
                {ok, HandleData} ->
                    case maps:get(<<"publicHandle">>, HandleData, undefined) of
                        undefined    -> [];
                        PublicHandle -> [{<<"cite-as">>, PublicHandle}]
                    end;
                _ ->
                    []
            end
    end.

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds type link data using Schema.org URIs.
%% Dual-typing:
%%   Dataset - content nature of the resource
%%   AboutPage - landing page nature of the resource
%% @end
%%--------------------------------------------------------------------
-spec build_type_data() -> [{binary(), binary()}].
build_type_data() ->
    [
        {<<"type">>, <<"https://schema.org/Dataset">>},
        {<<"type">>, <<"https://schema.org/AboutPage">>}
    ].


%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds item link data pointing to the shared root object's content URL:
%%   /api/v3/onezone/shares/data/{file_id}/content
%% Returns [] when the share cannot be resolved.
%% @end
%%--------------------------------------------------------------------
-spec build_item_data(od_share:id(), cowboy_req:req()) -> [{binary(), binary(), binary()}].
build_item_data(ShareId, Req) ->
    BaseUrl = build_base_url(Req),
    case od_share:get(ShareId) of
        {ok, #document{value = #od_share{
            space = SpaceId,
            root_file_uuid = RootFileUuid
        }}} ->
            ShareGuid = file_id:pack_share_guid(RootFileUuid, SpaceId, ShareId),
            case file_id:guid_to_objectid(ShareGuid) of
                {ok, RootFileObjectId} ->
                    ContentUrl = <<
                        BaseUrl/binary,
                        "/api/v3/onezone/shares/data/",
                        RootFileObjectId/binary,
                        "/content"
                    >>,
                    [{<<"item">>, ContentUrl, <<"application/x-tar">>}];
                {error, _} ->
                    []
            end;
        {error, _} ->
            []
    end.

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds describedby link data pointing to metadata document endpoints.
%%
%% When the share has an associated handle with a known metadata schema,
%% two endpoints are produced:
%%   - direct XML endpoint:  /share/:id/metadata/:format
%%   - OAI-PMH GetRecord:    /oai_pmh?verb=GetRecord&...
%%
%% Returns [] when there is no handle, the handle cannot be fetched,
%% or the schema is unrecognized.
%% @end
%%--------------------------------------------------------------------
-spec build_describedby(od_share:id(), map(), cowboy_req:req()) ->
    [{binary(), binary(), binary()} |
     {binary(), binary(), binary(), binary() | undefined}].
build_describedby(ShareId, ShareData, Req) ->
    BaseUrl   = build_base_url(Req),
    Host      = cowboy_req:host(Req),
    %% JSON-LD manifest link is always present. Source: FsF-I1-01M  https://www.fairsfair.eu/fairsfair-data-object-assessment-metrics-request-comments
    %% Only edm doesn't requre it.
    JsonLdUrl = <<BaseUrl/binary, "/share/", ShareId/binary, "/manifest-jsonld">>,
    JsonLdLink = {<<"describedby">>, JsonLdUrl, <<"application/ld+json">>, <<"https://schema.org">>},
    HandleLinks = case maps:get(<<"handleId">>, ShareData, undefined) of
        undefined -> [];
        HandleId ->
            case handle_logic:get_public_data(?ROOT, HandleId) of
                {ok, HandleData} ->
                    case maps:get(<<"metadataSchema">>, HandleData, undefined) of
                        undefined -> [];
                        Schema ->
                            case handle_metadata_schema:format_to_path(Schema) of
                                undefined -> [];
                                Path ->
                                    MimeType                     = handle_metadata_schema:schema_to_content_type(Schema),
                                    {DirectProfile, _OaiProfile} = handle_metadata_schema:schema_to_profiles(Schema),
                                    OaiId     = <<"oai:", Host/binary, ":", HandleId/binary>>,
                                    OaiEnc    = http_utils:url_encode(OaiId),
                                    OaiUrl    = <<BaseUrl/binary, "/oai_pmh?verb=GetRecord&identifier=",
                                                  OaiEnc/binary, "&metadataPrefix=", Schema/binary>>,
                                    DirectUrl = <<BaseUrl/binary, "/share/", ShareId/binary, "/metadata/", Path/binary>>,
                                    [
                                        {<<"describedby">>, DirectUrl, MimeType, DirectProfile},
                                        {<<"describedby">>, OaiUrl,    <<"text/xml">>, undefined}
                                    ]
                            end
                    end;
                _ ->
                    []
            end
    end,
    [JsonLdLink | HandleLinks].

%%%===================================================================
%%% Internal helpers
%%%===================================================================

%% @private
%% Converts a signposting tuple to a {Rel, LinksetEntry} pair for JSON grouping.
-spec signposting_tuple_to_linkset_entry(
    {binary(), binary()} |
    {binary(), binary(), binary()} |
    {binary(), binary(), binary(), binary() | undefined}
) -> {binary(), map()}.
signposting_tuple_to_linkset_entry({Rel, Href}) ->
    {Rel, #{<<"href">> => Href}};
signposting_tuple_to_linkset_entry({Rel, Href, Mime}) ->
    {Rel, #{<<"href">> => Href, <<"type">> => Mime}};
signposting_tuple_to_linkset_entry({Rel, Href, Mime, undefined}) ->
    {Rel, #{<<"href">> => Href, <<"type">> => Mime}};
signposting_tuple_to_linkset_entry({Rel, Href, Mime, Profile}) ->
    {Rel, #{<<"href">> => Href, <<"type">> => Mime, <<"profile">> => Profile}}.


-spec build_base_url(cowboy_req:req()) -> binary().
build_base_url(Req) ->
    <<"https://", (cowboy_req:host(Req))/binary>>.
