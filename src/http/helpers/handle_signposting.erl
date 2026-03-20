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
%%%   /share/:id/linkset       - RFC 9264 linkset document (cite-as, type, describedby)
%%%   /share/:id/metadata/:fmt - raw metadata XML
%%% @end
%%%-------------------------------------------------------------------
-module(handle_signposting).
-author("Adam Bista").

-include("datastore/oz_datastore_models.hrl").
-include("http/gui_paths.hrl").
-include_lib("ctool/include/logging.hrl").

%% Signposting API
-export([
    build_landing_link_header/2,
    build_linkset_url/2,
    build_linkset_json/3,
    build_landing_url/2,
    build_jsonld_url/2,
    build_cite_as_data/1,
    build_signposting_data/3,
    build_content_url/2
]).

%%%===================================================================
%%% Signposting API
%%%===================================================================

%%--------------------------------------------------------------------
%% @doc
%% Builds the HTTP "Link" header for the landing page response (HTTP 200).
%% Points to the linkset document: rel="linkset".
%% @end
%%--------------------------------------------------------------------
-spec build_landing_link_header(od_share:id(), cowboy_req:req()) ->
    #{binary() => binary()}.
build_landing_link_header(ShareId, Req) ->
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
%% Builds the RFC 9264 linkset JSON document for a share.
%% Groups all signposting tuples by relation type and anchors to
%% the canonical landing page URL.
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
    LinksetObj = maps:merge(#{<<"anchor">> => LandingUrl}, Grouped),
    json_utils:encode(#{<<"linkset">> => [LinksetObj]}).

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
%% Builds the absolute URL of the JSON-LD manifest endpoint.
%% @end
%%--------------------------------------------------------------------
-spec build_jsonld_url(od_share:id(), cowboy_req:req()) -> binary().
build_jsonld_url(ShareId, Req) ->
    BaseUrl = build_base_url(Req),
    Path = ?SHARE_JSONLD_MANIFEST_URN(ShareId),
    <<BaseUrl/binary, Path/binary>>.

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
        build_describedby_data(ShareId, ShareData, Req),
        build_jsonld_describedby_data(ShareId, Req)
    ]).




%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds describedby link data pointing to the JSON-LD manifest endpoint.
%% @end
%%--------------------------------------------------------------------
-spec build_jsonld_describedby_data(od_share:id(), cowboy_req:req()) ->
    [{binary(), binary(), binary()}].
build_jsonld_describedby_data(ShareId, Req) ->
    JsonLdUrl = build_jsonld_url(ShareId, Req),
    [{<<"describedby">>, JsonLdUrl, <<"application/ld+json">>}].

%%--------------------------------------------------------------------
%% @doc
%% Returns the absolute content-download URL for the share's root file,
%% or `undefined' when the share or its root file cannot be resolved.
%% @end
%%--------------------------------------------------------------------
-spec build_content_url(od_share:id(), cowboy_req:req()) -> binary() | undefined.
build_content_url(ShareId, Req) ->
    case build_item_data(ShareId, Req) of
        [{<<"item">>, ContentUrl, _}] -> ContentUrl;
        [] -> undefined
    end.

%%%===================================================================
%%% Internal link builders
%%%===================================================================

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds cite-as link data pointing to the persistent identifier (DOI/PID).
%% Returns [] when the share has no handle or no public handle URL.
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
%%   Dataset   - content nature of the resource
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
%% When the share has an associated handle, two endpoints are produced
%% in the handle's metadata schema:
%%   - direct XML endpoint:  /share/:id/metadata/:format
%%   - OAI-PMH GetRecord:    /oai_pmh?verb=GetRecord&...
%%
%% When there is no handle, falls back to the DataCite direct endpoint.
%% @end
%%--------------------------------------------------------------------
-spec build_describedby_data(od_share:id(), map(), cowboy_req:req()) ->
    [{binary(), binary(), binary()} |
     {binary(), binary(), binary(), binary() | undefined}].
build_describedby_data(ShareId, ShareData, Req) ->
    BaseUrl = build_base_url(Req),
    case maps:get(<<"handleId">>, ShareData, undefined) of
        undefined ->
            %% No handle – fall back to DataCite direct endpoint
            P   = <<"http://datacite.org/schema/kernel-4">>,
            Url = <<BaseUrl/binary, "/share/", ShareId/binary, "/metadata/datacite">>,
            [{<<"describedby">>, Url, <<"application/xml">>, P}];
        HandleId ->
            case handle_logic:get_public_data(?ROOT, HandleId) of
                {ok, HandleData} ->
                    Schema = maps:get(<<"metadataSchema">>, HandleData, <<"oai_dc">>),
                    build_describedby_for_schema(
                        BaseUrl, ShareId, HandleId, cowboy_req:host(Req), Schema
                    );
                _ ->
                    P   = <<"http://datacite.org/schema/kernel-4">>,
                    Url = <<BaseUrl/binary, "/share/", ShareId/binary, "/metadata/datacite">>,
                    [{<<"describedby">>, Url, <<"application/xml">>, P}]
            end
    end.

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds describedby entries for a specific metadata schema.
%% Produces both the direct /share/:id/metadata/:format endpoint and
%% the OAI-PMH GetRecord endpoint for the same format.
%% @end
%%--------------------------------------------------------------------
-spec build_describedby_for_schema(
    BaseUrl  :: binary(),
    ShareId  :: od_share:id(),
    HandleId :: od_handle:id(),
    Host     :: binary(),
    Schema   :: binary()
) -> [{binary(), binary(), binary()} |
      {binary(), binary(), binary(), binary() | undefined}].
build_describedby_for_schema(BaseUrl, ShareId, HandleId, Host, Schema) ->
    Path                        = handle_metadata_schema:format_to_path(Schema),
    MimeType                    = handle_metadata_schema:schema_to_content_type(Schema),
    {DirectProfile, _OaiProfile} = handle_metadata_schema:schema_to_profiles(Schema),
    OaiId     = <<"oai:", Host/binary, ":", HandleId/binary>>,
    OaiEnc    = http_utils:url_encode(OaiId),
    OaiUrl    = <<BaseUrl/binary, "/oai_pmh?verb=GetRecord&identifier=",
                  OaiEnc/binary, "&metadataPrefix=", Schema/binary>>,
    DirectUrl  = <<BaseUrl/binary, "/share/", ShareId/binary, "/metadata/", Path/binary>>,
    [
        {<<"describedby">>, DirectUrl, MimeType, DirectProfile},
        {<<"describedby">>, OaiUrl,    <<"text/xml">>, undefined}
    ].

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
    {Rel, #{<<"href">> => Href, <<"type">> => Mime, <<"profile">> => Profile}}.%% Reads the host from the request rather than from the Onezone config
%% so that signposting URLs match the address the client actually used
%% (important in dev environments and behind reverse proxies).
%% Port 443 is omitted as it is the default for HTTPS.
%% @end
%%--------------------------------------------------------------------
-spec build_base_url(cowboy_req:req()) -> binary().
build_base_url(Req) ->
    Host = cowboy_req:host(Req),
    Port = cowboy_req:port(Req),
    case Port of
        443 -> <<"https://", Host/binary>>;
        _   ->
            PortBin = integer_to_binary(Port),
            <<"https://", Host/binary, ":", PortBin/binary>>
    end.
