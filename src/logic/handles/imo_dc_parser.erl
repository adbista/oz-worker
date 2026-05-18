%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Parser: Dublin Core (oai_dc) parsed XML -> imo_record.
%%%
%%% Accepts root element: <metadata> or <oai_dc:dc>.
%%% All 15 DC elements are handled. Each can appear 0..N times.
%%% @end
%%%-------------------------------------------------------------------
-module(imo_dc_parser).
-author("Adam Bista").

-include("metadata/imo.hrl").
-include_lib("xmerl/include/xmerl.hrl").

-import(imo_parser_helpers, [extract_text/1, get_attr_value/2]).

-export([parse/1]).


%%--------------------------------------------------------------------
%% @doc
%% Parses a Dublin Core XML element into an #imo_record{}.
%% @end
%%--------------------------------------------------------------------
-spec parse(#xmlElement{}) -> {ok, #imo_record{}} | {error, invalid_metadata}.
parse(#xmlElement{name = Name, content = Content})
        when Name =:= metadata; Name =:= 'oai_dc:dc' ->
    Imo = lists:foldl(fun process_dc_element/2, #imo_record{source_schema = dc}, Content),
    {ok, Imo};
parse(_) ->
    {error, invalid_metadata}.


%%%===================================================================
%%% Internal functions
%%%===================================================================

%% @private
-spec process_dc_element(term(), #imo_record{}) -> #imo_record{}.
process_dc_element(#xmlElement{name = 'dc:identifier', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V ->
            Type = case is_url(V) of true -> <<"URL">>; false -> undefined end,
            Imo#imo_record{identifiers = [
                #imo_identifier{value = V, type = Type} | Imo#imo_record.identifiers
            ]}
    end;

process_dc_element(#xmlElement{name = 'dc:title', attributes = Attrs, content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V ->
            Lang = get_attr_value('xml:lang', Attrs),
            Title = #imo_title{value = V, lang = Lang},
            Imo#imo_record{titles = Imo#imo_record.titles ++ [Title]}
    end;

process_dc_element(#xmlElement{name = 'dc:creator', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V -> Imo#imo_record{creators = [make_agent(V) | Imo#imo_record.creators]}
    end;

process_dc_element(#xmlElement{name = 'dc:contributor', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V -> Imo#imo_record{contributors = [make_agent(V) | Imo#imo_record.contributors]}
    end;

process_dc_element(#xmlElement{name = 'dc:subject', attributes = Attrs, content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V ->
            Lang = get_attr_value('xml:lang', Attrs),
            Subj = case is_url(V) of
                true  -> #imo_subject{value = V, lang = Lang, value_uri = V};
                false -> #imo_subject{value = V, lang = Lang}
            end,
            Imo#imo_record{subjects = [Subj | Imo#imo_record.subjects]}
    end;

process_dc_element(#xmlElement{name = 'dc:description', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V ->
            Desc = #imo_description{value = V},
            Imo#imo_record{descriptions = Imo#imo_record.descriptions ++ [Desc]}
    end;

process_dc_element(#xmlElement{name = 'dc:publisher', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V -> Imo#imo_record{publishers = [make_agent(V) | Imo#imo_record.publishers]}
    end;

process_dc_element(#xmlElement{name = 'dc:date', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V -> Imo#imo_record{dates = [#imo_date{value = V} | Imo#imo_record.dates]}
    end;

process_dc_element(#xmlElement{name = 'dc:type', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V ->
            RT = case is_url(V) of
                true  -> #imo_resource_type{value = V, uri = V};
                false -> #imo_resource_type{value = V}
            end,
            Imo#imo_record{resource_types = [RT | Imo#imo_record.resource_types]}
    end;

process_dc_element(#xmlElement{name = 'dc:format', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V -> Imo#imo_record{formats = [make_term(V) | Imo#imo_record.formats]}
    end;

process_dc_element(#xmlElement{name = 'dc:source', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V -> Imo#imo_record{sources = [make_term(V) | Imo#imo_record.sources]}
    end;

process_dc_element(#xmlElement{name = 'dc:language', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V -> Imo#imo_record{languages = [make_term(V) | Imo#imo_record.languages]}
    end;

process_dc_element(#xmlElement{name = 'dc:relation', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V ->
            IdType = case is_url(V) of true -> <<"URL">>; false -> undefined end,
            Imo#imo_record{relations = [
                #imo_related_resource{value = V, identifier_type = IdType}
                | Imo#imo_record.relations
            ]}
    end;

process_dc_element(#xmlElement{name = 'dc:coverage', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V -> Imo#imo_record{coverage = [make_term(V) | Imo#imo_record.coverage]}
    end;

process_dc_element(#xmlElement{name = 'dc:rights', content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V ->
            R = case is_url(V) of
                true  -> #imo_rights{uri = V};
                false -> #imo_rights{text = V}
            end,
            Imo#imo_record{rights = [R | Imo#imo_record.rights]}
    end;

%% Qualified DC: <dcterms:license>...</dcterms:license>
%% Value may be a license URL (e.g. https://creativecommons.org/licenses/by/4.0/)
%% or a human-readable license name.
process_dc_element(#xmlElement{name = 'dcterms:license', attributes = Attrs, content = TC}, Imo) ->
    case extract_text(TC) of
        <<>> -> Imo;
        V ->
            Lang = get_attr_value('xml:lang', Attrs),
            License = case is_url(V) of
                true  -> #imo_license{uri = V, lang = Lang};
                false -> #imo_license{name = V, lang = Lang}
            end,
            Imo#imo_record{licenses = [License | Imo#imo_record.licenses]}
    end;

%% Ignore unknown elements and whitespace
process_dc_element(_, Imo) ->
    Imo.


%%%===================================================================
%%% URL / identifier detection helpers
%%%===================================================================

%% @private
%% Detects whether a raw DC text value looks like a URL.
-spec is_url(binary()) -> boolean().
is_url(<<"https://", _/binary>>) -> true;
is_url(<<"http://", _/binary>>) -> true;
is_url(_) -> false.

%% @private
%% Wraps a text value in #imo_term{}, populating the uri field when it looks like a URL.
-spec make_term(binary()) -> #imo_term{}.
make_term(V) ->
    case is_url(V) of
        true  -> #imo_term{value = V, uri = V};
        false -> #imo_term{value = V}
    end.

%% @private
%% Builds an #imo_agent{} from raw DC text.
%% When the value is a URL, also checks whether it is an ORCID or ROR identifier.
-spec make_agent(binary()) -> #imo_agent{}.
make_agent(V) ->
    case is_url(V) of
        false ->
            #imo_agent{name = V};
        true ->
            case detect_agent_identifier(V) of
                undefined ->
                    #imo_agent{name = V, uri = V};
                {NameType, AgentId} ->
                    #imo_agent{name = V, uri = V, name_type = NameType, identifiers = [AgentId]}
            end
    end.

%% @private
%% Checks a URL for known identifier patterns (ORCID, ROR).
-spec detect_agent_identifier(binary()) -> {binary(), #imo_agent_identifier{}} | undefined.
detect_agent_identifier(Url) ->
    Lower = string:lowercase(Url),
    case binary:match(Lower, <<"orcid">>) of
        {_, _} ->
            {<<"Personal">>, #imo_agent_identifier{
                value = Url,
                scheme = <<"ORCID">>,
                scheme_uri = <<"https://orcid.org">>
            }};
        nomatch ->
            case binary:match(Lower, <<"ror.org">>) of
                {_, _} ->
                    {<<"Organizational">>, #imo_agent_identifier{
                        value = Url,
                        scheme = <<"ROR">>,
                        scheme_uri = <<"https://ror.org">>
                    }};
                nomatch ->
                    undefined
            end
    end.


