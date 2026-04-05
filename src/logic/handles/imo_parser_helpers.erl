%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Shared helper functions for IMO metadata parsers.
%%%
%%% Contains XML extraction utilities and parameterized record parsers
%%% reused across DC, DataCite, OpenAIRE, and EDM parsers.
%%% @end
%%%-------------------------------------------------------------------
-module(imo_parser_helpers).
-author("Adam Bista").

-include("metadata/imo.hrl").
-include_lib("xmerl/include/xmerl.hrl").

-export([
    extract_text/1,
    get_attr_value/2,
    normalize_empty/1,
    get_rdf_resource/1,
    get_rdf_about/1,
    parse_text_uri_term/2,
    parse_text_uri_agent/2
]).


%%--------------------------------------------------------------------
%% @doc Extracts concatenated text content from XML child nodes.
%%
%% Example:
%%   <dc:title>Hello World</dc:title>
%%   extract_text(ChildNodes) => <<"Hello World">>
%% @end
%%--------------------------------------------------------------------
-spec extract_text([term()]) -> binary().
extract_text(Content) ->
    Raw = unicode:characters_to_binary(lists:flatten([
        V || #xmlText{value = V} <- Content
    ])),
    normalize_whitespace(Raw).

%% @private Collapses newlines, tabs, and multiple spaces into a single
%% space and trims leading/trailing whitespace.
-spec normalize_whitespace(binary()) -> binary().
normalize_whitespace(Bin) ->
    %% Replace any run of whitespace characters with a single space
    Collapsed = re:replace(Bin, <<"\\s+">>, <<" ">>, [global, {return, binary}]),
    string:trim(Collapsed).


%%--------------------------------------------------------------------
%% @doc Extracts a named XML attribute value as binary.
%%
%% Example:
%%   <title xml:lang="en">...</title>
%%   get_attr_value('xml:lang', Attrs) => <<"en">>
%% @end
%%--------------------------------------------------------------------
-spec get_attr_value(atom(), [#xmlAttribute{}]) -> undefined | binary().
get_attr_value(Name, Attrs) ->
    case lists:keyfind(Name, #xmlAttribute.name, Attrs) of
        #xmlAttribute{value = Value} -> list_to_binary(Value);
        false -> undefined
    end.


%%--------------------------------------------------------------------
%% @doc Treats empty binary as undefined.
%%
%% Guards against rdf:about="" or rdf:resource="" producing valid values.
%% @end
%%--------------------------------------------------------------------
-spec normalize_empty(undefined | binary()) -> undefined | binary().
normalize_empty(undefined) -> undefined;
normalize_empty(<<>>) -> undefined;
normalize_empty(V) -> V.


%%--------------------------------------------------------------------
%% @doc Extracts rdf:resource attribute, normalizing empty to undefined.
%%
%% Example:
%%   <dc:type rdf:resource="http://vocab.getty.edu/aat/300028051"/>
%%   get_rdf_resource(Attrs) => <<"http://vocab.getty.edu/aat/300028051">>
%% @end
%%--------------------------------------------------------------------
-spec get_rdf_resource([#xmlAttribute{}]) -> undefined | binary().
get_rdf_resource(Attrs) ->
    normalize_empty(get_attr_value('rdf:resource', Attrs)).


%%--------------------------------------------------------------------
%% @doc Extracts rdf:about attribute, normalizing empty to undefined.
%%
%% Example:
%%   <edm:WebResource rdf:about="https://example.com/file.obj"/>
%%   get_rdf_about(Attrs) => <<"https://example.com/file.obj">>
%% @end
%%--------------------------------------------------------------------
-spec get_rdf_about([#xmlAttribute{}]) -> undefined | binary().
get_rdf_about(Attrs) ->
    normalize_empty(get_attr_value('rdf:about', Attrs)).


%%--------------------------------------------------------------------
%% @doc Extracts text content and rdf:resource, returns #imo_term{} or skip.
%%
%% Handles the common RDF/XML pattern where a property carries its value
%% either as text content or as a URI reference (rdf:resource attribute).
%%
%% Example (text):
%%   <dc:language>deu</dc:language>
%%   => #imo_term{value = <<"deu">>}
%%
%% Example (URI):
%%   <dcterms:spatial rdf:resource="http://sws.geonames.org/3099434/"/>
%%   => #imo_term{value = <<"http://...">>, uri = <<"http://...">>}
%% @end
%%--------------------------------------------------------------------
-spec parse_text_uri_term([#xmlAttribute{}], [term()]) -> skip | #imo_term{}.
parse_text_uri_term(Attrs, Content) ->
    Text = extract_text(Content),
    RdfUri = get_rdf_resource(Attrs),
    case {Text, RdfUri} of
        {<<>>, undefined} -> skip;
        {<<>>, Uri}       -> #imo_term{value = Uri, uri = Uri};
        {V, _}            -> #imo_term{value = V, uri = RdfUri}
    end.


%%--------------------------------------------------------------------
%% @doc Extracts text content and rdf:resource, returns #imo_agent{} or skip.
%%
%% Example (text):
%%   <dc:creator>Jan Kowalski</dc:creator>
%%   => #imo_agent{name = <<"Jan Kowalski">>}
%%
%% Example (URI):
%%   <dc:creator rdf:resource="http://viaf.org/viaf/123456"/>
%%   => #imo_agent{name = <<"http://viaf...">>  , uri = <<"http://viaf...">>}
%% @end
%%--------------------------------------------------------------------
-spec parse_text_uri_agent([#xmlAttribute{}], [term()]) -> skip | #imo_agent{}.
parse_text_uri_agent(Attrs, Content) ->
    Text = extract_text(Content),
    RdfUri = get_rdf_resource(Attrs),
    case {Text, RdfUri} of
        {<<>>, undefined} -> skip;
        {<<>>, Uri}       -> #imo_agent{name = Uri, uri = Uri};
        {V, _}            -> #imo_agent{name = V, uri = RdfUri}
    end.

