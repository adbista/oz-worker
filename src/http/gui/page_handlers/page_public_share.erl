%%%-------------------------------------------------------------------
%%% @author Lukasz Opiola
%%% @copyright (C) 2018 ACK CYFRONET AGH
%%% This software is released under the MIT license 
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% This module implements dynamic_page_behaviour and is called
%%% when public share path is visited.
%%% Implements FAIR Signposting for machine-actionable landing pages.
%%% @end
%%%-------------------------------------------------------------------
-module(page_public_share).
-author("Lukasz Opiola").

-behaviour(dynamic_page_behaviour).

-include("http/gui_paths.hrl").
-include("datastore/oz_datastore_models.hrl").
-include_lib("ctool/include/http/codes.hrl").
-include_lib("ctool/include/http/headers.hrl").
-include_lib("ctool/include/logging.hrl").

-export([handle/2]).

%%%===================================================================
%%% API
%%%===================================================================

%%--------------------------------------------------------------------
%% @doc
%% {@link dynamic_page_behaviour} callback handle/2.
%% Handles GET and HEAD requests for public share landing pages.
%% Adds FAIR Signposting headers for machine discoverability.
%% @end
%%--------------------------------------------------------------------
-spec handle(gui:method(), cowboy_req:req()) -> cowboy_req:req().
handle(<<"GET">>, Req) ->
    ShareId = cowboy_req:binding(?SHARE_ID_BINDING, Req),
    try
        % Get share details to construct signposting headers
        SignpostingHeaders = case share_logic:get_public_data(?ROOT, ShareId) of
            {ok, ShareData} ->
                build_signposting_headers(ShareId, ShareData, Req);
            {error, _} ->
                #{}
        end,
        
        Uri = oz_worker:get_uri(gui_static:oz_worker_gui_path(?PUBLIC_SHARE_GUI_PATH(ShareId))),
        
        % Merge signposting headers with location header
        Headers = maps:merge(SignpostingHeaders, #{?HDR_LOCATION => Uri}),
        
        cowboy_req:reply(?HTTP_303_SEE_OTHER, Headers, Req)
    catch Class:Reason:Stacktrace ->
        ?debug_exception("Error while redirecting to public share", Class, Reason, Stacktrace),
        cowboy_req:reply(?HTTP_400_BAD_REQUEST, Req)
    end;

handle(<<"HEAD">>, Req) ->
    handle(<<"GET">>, Req).


%%%===================================================================
%%% Internal functions
%%%===================================================================

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds FAIR Signposting headers according to the specification.
%% Implements mandatory relations: cite-as, type, describedby
%% @end
%%--------------------------------------------------------------------
-spec build_signposting_headers(od_share:id(), map(), cowboy_req:req()) -> #{binary() => binary()}.
build_signposting_headers(ShareId, ShareData, Req) ->
    % Build all Link header parts
    LinkParts = lists:flatten([
        build_cite_as_link(ShareData),
        build_type_links(),
        build_describedby_links(ShareId, ShareData, Req)
    ]),
    
    % Join all parts with ", " separator
    case LinkParts of
        [] -> 
            #{};
        _ ->
            LinkHeader = iolist_to_binary(lists:join(<<", ">>, LinkParts)),
            #{<<"link">> => LinkHeader}
    end.

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds cite-as link pointing to the persistent identifier (PID/DOI).
%% This creates the confirmable loop: PID -> landing page -> cite-as: PID
%% @end
%%--------------------------------------------------------------------
-spec build_cite_as_link(map()) -> [binary()].
build_cite_as_link(ShareData) ->
    case maps:get(<<"handleId">>, ShareData, undefined) of
        undefined ->
            [];
        HandleId ->
            % Get the public handle (DOI/PID) for this share
            case handle_logic:get_public_data(?ROOT, HandleId) of
                {ok, HandleData} ->
                    case maps:get(<<"publicHandle">>, HandleData, undefined) of
                        undefined -> [];
                        PublicHandle -> [<<"<", PublicHandle/binary, ">; rel=\"cite-as\"">>]
                    end;
                _ ->
                    []
            end
    end.

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds type links for resource typing using Schema.org URIs.
%% Dual-typing strategy: Dataset (content) + AboutPage (landing page nature).
%% @end
%%--------------------------------------------------------------------
-spec build_type_links() -> [binary()].
build_type_links() ->
    [
        <<"<https://schema.org/Dataset>; rel=\"type\"">>,
        <<"<https://schema.org/AboutPage>; rel=\"type\"">>
    ].

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds describedby links pointing to metadata endpoints.
%% Points to metadata in the specific format used by the handle.
%% Both direct XML endpoint and OAI-PMH endpoint use the same metadata format.
%% @end
%%--------------------------------------------------------------------
-spec build_describedby_links(od_share:id(), map(), cowboy_req:req()) -> [binary()].
build_describedby_links(ShareId, ShareData, Req) ->
    % Get the base URL for metadata endpoint
    Scheme = cowboy_req:scheme(Req),
    Host = cowboy_req:host(Req),
    Port = cowboy_req:port(Req),
    
    % Build base URL
    BaseUrl = case {Scheme, Port} of
        {<<"https">>, 443} -> <<"https://", Host/binary>>;
        {<<"http">>, 80} -> <<"http://", Host/binary>>;
        _ -> <<Scheme/binary, "://", Host/binary, ":", (integer_to_binary(Port))/binary>>
    end,
    
    % Get handle info to determine metadata schema
    case maps:get(<<"handleId">>, ShareData, undefined) of
        undefined ->
            % No handle - return only basic DataCite XML metadata endpoint
            MetadataUrl = <<BaseUrl/binary, "/share/", ShareId/binary, "/metadata/datacite">>,
            [<<"<", MetadataUrl/binary, ">; rel=\"describedby\"; type=\"application/xml\"">>];
        
        HandleId ->
            % Handle exists - get its metadata schema and build appropriate links
            case handle_logic:get_public_data(?ROOT, HandleId) of
                {ok, HandleData} ->
                    MetadataSchema = maps:get(<<"metadataSchema">>, HandleData, <<"oai_dc">>),
                    build_describedby_links_for_schema(BaseUrl, ShareId, HandleId, Host, MetadataSchema);
                _ ->
                    % Fallback if handle data unavailable
                    MetadataUrl = <<BaseUrl/binary, "/share/", ShareId/binary, "/metadata/datacite">>,
                    [<<"<", MetadataUrl/binary, ">; rel=\"describedby\"; type=\"application/xml\"">>]
            end
    end.

%%--------------------------------------------------------------------
%% @private
%% @doc
%% Builds describedby links for a specific metadata schema.
%% Creates both direct XML endpoint and OAI-PMH endpoint for the same format.
%% @end
%%--------------------------------------------------------------------
-spec build_describedby_links_for_schema(binary(), od_share:id(), od_handle:id(), binary(), binary()) -> [binary()].
build_describedby_links_for_schema(BaseUrl, ShareId, HandleId, Domain, MetadataSchema) ->
    % Map metadata schema to URL path component
    % Metadata schemas: oai_dc, edm, oai_datacite, datacite
    MetadataPath = case MetadataSchema of
        <<"oai_dc">> -> <<"dc">>;           % Dublin Core
        <<"edm">> -> <<"edm">>;             % Europeana Data Model  
        <<"oai_datacite">> -> <<"datacite">>; % DataCite in OAI format
        <<"datacite">> -> <<"datacite">>;   % DataCite
        _ -> <<"datacite">>                  % Default fallback
    end,
    
    % Determine MIME type based on schema
    MimeType = case MetadataSchema of
        <<"edm">> -> <<"application/rdf+xml">>;
        _ -> <<"application/xml">>
    end,
    
    % Build OAI identifier: oai:<domain>:<handleId>
    OaiIdentifier = <<"oai:", Domain/binary, ":", HandleId/binary>>,
    EncodedIdentifier = http_utils:url_encode(OaiIdentifier),
    
    % Build OAI-PMH GetRecord URL for this specific metadata format
    OaiPmhUrl = <<BaseUrl/binary, "/oai_pmh?verb=GetRecord&identifier=", 
                  EncodedIdentifier/binary, "&metadataPrefix=", MetadataSchema/binary>>,
    
    % Build direct metadata XML endpoint URL with proper format
    MetadataUrl = <<BaseUrl/binary, "/share/", ShareId/binary, "/metadata/", MetadataPath/binary>>,
    
    [
        <<"<", MetadataUrl/binary, ">; rel=\"describedby\"; type=\"", MimeType/binary, "\"">>,
        <<"<", OaiPmhUrl/binary, ">; rel=\"describedby\"; type=\"", MimeType/binary, "\"">>
    ].
