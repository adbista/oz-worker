%%%-------------------------------------------------------------------
%%% @author Adam Bista
%%% @copyright (C) 2026 ACK CYFRONET AGH
%%% This software is released under the MIT license
%%% cited in 'LICENSE.txt'.
%%% @end
%%%-------------------------------------------------------------------
%%% @doc
%%% Parser: EDM / Eureka3D parsed XML → imo_record.
%%%
%%% Accepts root element: <rdf:RDF>.
%%% Decomposes EDM structure into semantic IMO fields:
%%%   edm:ProvidedCHO  → titles, alternative_titles, identifiers, creators,
%%%                      contributors, publishers, subjects, descriptions,
%%%                      languages, dates, rights, resource_type, formats,
%%%                      sources, relations, coverage, spatial, temporal,
%%%                      is_part_of
%%%   edm:WebResource  → descriptions (→ distribution.description), formats, rights
%%%   ore:Aggregation  → publishers, content_urls, rights
%%% @end
%%%-------------------------------------------------------------------
-module(imo_edm_parser).
-author("Adam Bista").

-include("metadata/imo.hrl").
-include_lib("xmerl/include/xmerl.hrl").

-export([parse/1]).


-spec parse(#xmlElement{}) -> {ok, #imo_record{}} | {error, invalid_metadata}.
parse(#xmlElement{name = 'rdf:RDF', content = Children}) ->
    Imo = lists:foldl(fun process_rdf_child/2, #imo_record{source_schema = edm}, Children),
    {ok, Imo};
parse(_) ->
    {error, invalid_metadata}.


%%%===================================================================
%%% Top-level children of <rdf:RDF>
%%%===================================================================

%% @private
-spec process_rdf_child(term(), #imo_record{}) -> #imo_record{}.

%% <edm:ProvidedCHO rdf:about="...">...</edm:ProvidedCHO>
%% rdf:about is NOT added to identifiers — it is a system URI (typically
%% the public handle URL, set by the metadata plugin) already captured
%% as @id and url in the JSON-LD output. dc:identifier inside ProvidedCHO
%% carries the actual metadata identifier.
process_rdf_child(#xmlElement{name = 'edm:ProvidedCHO', content = Children}, Imo) ->
    lists:foldl(fun process_provided_cho_child/2, Imo, Children);

%% <edm:WebResource rdf:about="...">...</edm:WebResource>
%% rdf:about on WebResource is an RDF node identifier, not a download link.
%% The actual downloadable representation comes from edm:isShownBy in
%% ore:Aggregation. Adding rdf:about here would duplicate that entry.
%% WebResource properties (dc:description, dc:type, edm:rights) are still
%% parsed and attached to distributions via the converter.
process_rdf_child(#xmlElement{name = 'edm:WebResource', content = Children}, Imo) ->
    lists:foldl(fun process_web_resource_child/2, Imo, Children);

%% <ore:Aggregation rdf:about="...">
%% rdf:about on Aggregation is ignored — it is a system-generated value
%% (typically handle + "_AGG") with no discovery value for Schema.org.
process_rdf_child(#xmlElement{name = 'ore:Aggregation', attributes = _Attrs, content = Children}, Imo) ->
    lists:foldl(fun process_aggregation_child/2, Imo, Children);

%% Ignore other top-level elements
process_rdf_child(_, Imo) ->
    Imo.


%%%===================================================================
%%% Children of edm:ProvidedCHO
%%%===================================================================

%% @private
-spec process_provided_cho_child(term(), #imo_record{}) -> #imo_record{}.

%% <dc:title xml:lang="en">Title</dc:title>
process_provided_cho_child(#xmlElement{name = 'dc:title', attributes = Attrs, content = TC}, Imo) ->
    Lang = get_attr_value('xml:lang', Attrs),
    Imo#imo_record{titles = Imo#imo_record.titles ++ [
        #imo_title{value = extract_text(TC), lang = Lang}
    ]};

%% <dc:type>book</dc:type> or <dc:type rdf:resource="http://vocab.../"/>
%% Maps to resource_type.value (text) and/or resource_type.uri (reference).
%% Distinct from edm:type which is the general media category.
%% Both are emitted as additionalType by the converter, with dedup.
process_provided_cho_child(#xmlElement{name = 'dc:type', attributes = Attrs, content = TC}, Imo) ->
    Text = extract_text(TC),
    Uri = get_rdf_resource(Attrs),
    Value = case Text of <<>> -> undefined; _ -> Text end,
    Imo#imo_record{resource_type = case Imo#imo_record.resource_type of
        undefined ->
            #imo_resource_type{value = Value, uri = Uri};
        #imo_resource_type{} = Existing ->
            E1 = case Value of
                undefined -> Existing;
                _ -> Existing#imo_resource_type{value = Value}
            end,
            case Uri of
                undefined -> E1;
                _ -> E1#imo_resource_type{uri = Uri}
            end
    end};

%% <dc:language>deu</dc:language> or <dc:language rdf:resource="http://lexvo.org/..."/>
process_provided_cho_child(#xmlElement{name = 'dc:language', attributes = Attrs, content = TC}, Imo) ->
    Imo#imo_record{languages = Imo#imo_record.languages ++ [extract_text_or_resource(TC, Attrs)]};

%% <edm:type>TEXT</edm:type>
%% Maps to resource_type.general — the broad EDM category (TEXT, IMAGE,
%% SOUND, VIDEO, 3D). Europeana notes this refers to the digital medium,
%% not the original CHO. The converter filters it against @type to avoid
%% emitting "Dataset" as additionalType when it's already a declared @type.
process_provided_cho_child(#xmlElement{name = 'edm:type', content = TC}, Imo) ->
    General = extract_text(TC),
    Imo#imo_record{resource_type = case Imo#imo_record.resource_type of
        undefined ->
            #imo_resource_type{general = General};
        #imo_resource_type{} = Existing ->
            Existing#imo_resource_type{general = General}
    end};

%% <dcterms:isPartOf>EUreka3D</dcterms:isPartOf> or rdf:resource
process_provided_cho_child(#xmlElement{name = 'dcterms:isPartOf', attributes = Attrs, content = TC}, Imo) ->
    Imo#imo_record{is_part_of = Imo#imo_record.is_part_of ++ [extract_text_or_resource(TC, Attrs)]};

%% <dc:identifier>some/internal/identifier/123456</dc:identifier>
process_provided_cho_child(#xmlElement{name = 'dc:identifier', content = TC}, Imo) ->
    Imo#imo_record{identifiers = Imo#imo_record.identifiers ++ [
        #imo_identifier{value = extract_text(TC)}
    ]};

%% <dc:description>...</dc:description> inside ProvidedCHO
process_provided_cho_child(#xmlElement{name = 'dc:description', content = TC}, Imo) ->
    Imo#imo_record{descriptions = Imo#imo_record.descriptions ++ [
        #imo_description{value = extract_text(TC)}
    ]};

%% <dc:creator>Author Name</dc:creator> or <dc:creator rdf:resource="http://viaf.org/..."/>
process_provided_cho_child(#xmlElement{name = 'dc:creator', attributes = Attrs, content = TC}, Imo) ->
    Imo#imo_record{creators = Imo#imo_record.creators ++ [
        #imo_agent{name = extract_text_or_resource(TC, Attrs)}
    ]};

%% <dc:contributor>Contributor</dc:contributor> or <dc:contributor rdf:resource="..."/>
process_provided_cho_child(#xmlElement{name = 'dc:contributor', attributes = Attrs, content = TC}, Imo) ->
    Imo#imo_record{contributors = Imo#imo_record.contributors ++ [
        #imo_agent{name = extract_text_or_resource(TC, Attrs)}
    ]};

%% <dc:publisher>Publisher</dc:publisher> or <dc:publisher rdf:resource="..."/>
process_provided_cho_child(#xmlElement{name = 'dc:publisher', attributes = Attrs, content = TC}, Imo) ->
    Imo#imo_record{publishers = Imo#imo_record.publishers ++ [extract_text_or_resource(TC, Attrs)]};

%% <dc:subject>keyword</dc:subject> or <dc:subject rdf:resource="http://vocab.../"/>
process_provided_cho_child(#xmlElement{name = 'dc:subject', attributes = Attrs, content = TC}, Imo) ->
    Imo#imo_record{subjects = Imo#imo_record.subjects ++ [extract_text_or_resource(TC, Attrs)]};

%% <dc:date>2024-01-01</dc:date>
process_provided_cho_child(#xmlElement{name = 'dc:date', content = TC}, Imo) ->
    Imo#imo_record{dates = Imo#imo_record.dates ++ [
        #imo_date{value = extract_text(TC)}
    ]};

%% <dcterms:created>2023-06-15</dcterms:created>
process_provided_cho_child(#xmlElement{name = 'dcterms:created', content = TC}, Imo) ->
    Imo#imo_record{dates = Imo#imo_record.dates ++ [
        #imo_date{value = extract_text(TC), date_type = <<"Created">>}
    ]};

%% <dcterms:issued>2024-01-01</dcterms:issued>
process_provided_cho_child(#xmlElement{name = 'dcterms:issued', content = TC}, Imo) ->
    Imo#imo_record{dates = Imo#imo_record.dates ++ [
        #imo_date{value = extract_text(TC), date_type = <<"Issued">>}
    ]};

%% <dc:rights>text</dc:rights> or <dc:rights rdf:resource="http://..."/>
process_provided_cho_child(#xmlElement{name = 'dc:rights', attributes = Attrs, content = TC}, Imo) ->
    Rights = case get_rdf_resource(Attrs) of
        undefined -> #imo_rights{text = extract_text(TC)};
        Uri -> #imo_rights{uri = Uri}
    end,
    Imo#imo_record{rights = Imo#imo_record.rights ++ [Rights]};

%% <dc:source>Source</dc:source> or <dc:source rdf:resource="..."/>
process_provided_cho_child(#xmlElement{name = 'dc:source', attributes = Attrs, content = TC}, Imo) ->
    Imo#imo_record{sources = Imo#imo_record.sources ++ [extract_text_or_resource(TC, Attrs)]};

%% <dc:relation>Related</dc:relation> or <dc:relation rdf:resource="..."/>
process_provided_cho_child(#xmlElement{name = 'dc:relation', attributes = Attrs, content = TC}, Imo) ->
    Imo#imo_record{relations = Imo#imo_record.relations ++ [extract_text_or_resource(TC, Attrs)]};

%% <dc:coverage>coverage</dc:coverage> or <dc:coverage rdf:resource="..."/>
process_provided_cho_child(#xmlElement{name = 'dc:coverage', attributes = Attrs, content = TC}, Imo) ->
    Imo#imo_record{coverage = Imo#imo_record.coverage ++ [extract_text_or_resource(TC, Attrs)]};

%% <dc:format>application/pdf</dc:format> or <dc:format rdf:resource="..."/>
process_provided_cho_child(#xmlElement{name = 'dc:format', attributes = Attrs, content = TC}, Imo) ->
    Imo#imo_record{formats = Imo#imo_record.formats ++ [extract_text_or_resource(TC, Attrs)]};

%% <dcterms:alternative xml:lang="en">Alternative Title</dcterms:alternative>
process_provided_cho_child(#xmlElement{name = 'dcterms:alternative', attributes = Attrs, content = TC}, Imo) ->
    Lang = get_attr_value('xml:lang', Attrs),
    Imo#imo_record{alternative_titles = Imo#imo_record.alternative_titles ++ [
        #imo_title{value = extract_text(TC), lang = Lang}
    ]};

%% <dcterms:spatial>Warsaw</dcterms:spatial> or <dcterms:spatial rdf:resource="..."/>
process_provided_cho_child(#xmlElement{name = 'dcterms:spatial', attributes = Attrs, content = TC}, Imo) ->
    Imo#imo_record{spatial = Imo#imo_record.spatial ++ [extract_text_or_resource(TC, Attrs)]};

%% <dcterms:temporal>19th century</dcterms:temporal> or rdf:resource
process_provided_cho_child(#xmlElement{name = 'dcterms:temporal', attributes = Attrs, content = TC}, Imo) ->
    Imo#imo_record{temporal = Imo#imo_record.temporal ++ [extract_text_or_resource(TC, Attrs)]};

process_provided_cho_child(_, Imo) ->
    Imo.


%%%===================================================================
%%% Children of edm:WebResource
%%%===================================================================

%% @private
-spec process_web_resource_child(term(), #imo_record{}) -> #imo_record{}.

%% <dc:description>...</dc:description> inside WebResource
%% Tagged as "WebResource" — describes the digital representation (e.g. a 3D
%% scan), not the CHO itself. The converter routes these to
%% distribution.description, keeping dataset description separate.
process_web_resource_child(#xmlElement{name = 'dc:description', content = TC}, Imo) ->
    Imo#imo_record{descriptions = Imo#imo_record.descriptions ++ [
        #imo_description{value = extract_text(TC), description_type = <<"WebResource">>}
    ]};

%% <dc:type>PMG</dc:type> or <dc:type rdf:resource="..."/> — media format.
%% In EDM, dc:type inside WebResource describes the digital format, not the
%% CHO type. This is semantically closer to dc:format, so it maps to formats
%% rather than resource_type (which holds dc:type from ProvidedCHO).
process_web_resource_child(#xmlElement{name = 'dc:type', attributes = Attrs, content = TC}, Imo) ->
    Imo#imo_record{formats = Imo#imo_record.formats ++ [extract_text_or_resource(TC, Attrs)]};

%% <edm:rights rdf:resource="http://creativecommons.org/licenses/by-nc-nd/4.0/"/>
process_web_resource_child(#xmlElement{name = 'edm:rights', attributes = Attrs}, Imo) ->
    case get_rdf_resource(Attrs) of
        undefined -> Imo;
        Uri ->
            Imo#imo_record{rights = Imo#imo_record.rights ++ [
                #imo_rights{uri = Uri}
            ]}
    end;

process_web_resource_child(_, Imo) ->
    Imo.


%%%===================================================================
%%% Children of ore:Aggregation
%%%===================================================================

%% @private
-spec process_aggregation_child(term(), #imo_record{}) -> #imo_record{}.

%% <edm:dataProvider>Europeana Foundation</edm:dataProvider>
%% Note: edm:dataProvider is semantically the data-contributing institution
%% in the EDM aggregation chain, not the CHO's publisher. Mapped to
%% publishers as a pragmatic fallback — EDM records rarely have
%% dc:publisher on ProvidedCHO, and Google Dataset Search requires
%% a publisher for proper citation. If dc:publisher is present on
%% ProvidedCHO, it will appear first in the list.
process_aggregation_child(#xmlElement{name = 'edm:dataProvider', attributes = Attrs, content = TC}, Imo) ->
    Imo#imo_record{publishers = Imo#imo_record.publishers ++ [extract_text_or_resource(TC, Attrs)]};

%% <edm:provider>Europeana Foundation</edm:provider>
%% Same rationale as edm:dataProvider above.
process_aggregation_child(#xmlElement{name = 'edm:provider', attributes = Attrs, content = TC}, Imo) ->
    Imo#imo_record{publishers = Imo#imo_record.publishers ++ [extract_text_or_resource(TC, Attrs)]};

%% <edm:isShownBy rdf:resource="https://eureka3d.vm.fedcloud.eu/3d/FILE_ID"/>
process_aggregation_child(#xmlElement{name = 'edm:isShownBy', attributes = Attrs}, Imo) ->
    case get_rdf_resource(Attrs) of
        undefined -> Imo;
        Url ->
            Imo#imo_record{content_urls = Imo#imo_record.content_urls ++ [
                #imo_content_url{url = Url, relation = is_shown_by}
            ]}
    end;

%% <edm:isShownAt rdf:resource="https://example.com/show/oai:zxpp0/dfgs22bma9w"/>
process_aggregation_child(#xmlElement{name = 'edm:isShownAt', attributes = Attrs}, Imo) ->
    case get_rdf_resource(Attrs) of
        undefined -> Imo;
        Url ->
            Imo#imo_record{content_urls = Imo#imo_record.content_urls ++ [
                #imo_content_url{url = Url, relation = is_shown_at}
            ]}
    end;

%% <edm:rights rdf:resource="http://rightsstatements.org/vocab/NoC-OKLR/1.0/"/>
process_aggregation_child(#xmlElement{name = 'edm:rights', attributes = Attrs}, Imo) ->
    case get_rdf_resource(Attrs) of
        undefined -> Imo;
        Uri ->
            Imo#imo_record{rights = Imo#imo_record.rights ++ [
                #imo_rights{uri = Uri}
            ]}
    end;

process_aggregation_child(_, Imo) ->
    Imo.


%%%===================================================================
%%% Helpers
%%%===================================================================

%% @private
-spec get_rdf_resource([#xmlAttribute{}]) -> undefined | binary().
get_rdf_resource(Attrs) ->
    get_attr_value('rdf:resource', Attrs).


%% @private
-spec get_attr_value(atom(), [#xmlAttribute{}]) -> undefined | binary().
get_attr_value(Name, Attrs) ->
    case lists:keyfind(Name, #xmlAttribute.name, Attrs) of
        #xmlAttribute{value = Value} -> list_to_binary(Value);
        false -> undefined
    end.


%% @private
-spec extract_text([term()]) -> binary().
extract_text(Content) ->
    list_to_binary(lists:flatten([
        V || #xmlText{value = V} <- Content
    ])).


%% @private — extracts text content; falls back to rdf:resource if text is empty.
%% In RDF/XML, any DC property can carry its value either as literal text
%% content (<dc:subject>art</dc:subject>) or as a URI reference
%% (<dc:subject rdf:resource="http://vocab.getty.edu/aat/300028051"/>).
%% This helper unifies both forms into a single binary value.
-spec extract_text_or_resource([term()], [#xmlAttribute{}]) -> binary().
extract_text_or_resource(Content, Attrs) ->
    case extract_text(Content) of
        <<>> ->
            case get_rdf_resource(Attrs) of
                undefined -> <<>>;
                Uri -> Uri
            end;
        Text -> Text
    end.
